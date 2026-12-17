# PNG output, so schematics also show in notebooks Jupyter doesn't trust.
#
# Jupyter renders `image/svg+xml` output only in *trusted* notebooks: one this user ran, or
# explicitly trusted (`jupyter trust`). A notebook opened from someone else (a submitted
# assignment, a download) is untrusted, and its SVG outputs don't show until the cells are
# re-run. PNG is always safe to show, so every schematic also carries a PNG copy: a trusted
# notebook shows the sharp SVG, an untrusted one falls back to the PNG.
#
# The PNG is rasterized from the same SVG text with librsvg (on Cairo), through their C API.

using Librsvg_jll: librsvg
using Cairo_jll: libcairo
using Glib_jll: libgobject, libglib

const PNG_OUTPUT = Ref(true)
const PNG_SCALE = Ref(1.0)
const PNG_FAILED = Ref(false)

"""
    png_output(enabled::Bool=true; scale=1.0)

Turn the PNG copy that accompanies each schematic in notebook output on or off, and set its
resolution. Notebooks show the PNG only where the SVG can't be shown (notebooks Jupyter
doesn't trust, e.g. one submitted by someone else), so it normally stays on.

`scale` multiplies the PNG's pixel size. At 1 the PNG is exactly the size of the SVG; larger
values are sharper on high-resolution screens but also display larger. Turning it off makes
saved notebooks smaller.
"""
function png_output(enabled::Bool=true; scale::Real=PNG_SCALE[])
    scale > 0 || throw(ArgumentError("scale must be positive"))
    PNG_OUTPUT[] = enabled
    PNG_SCALE[] = Float64(scale)
    PNG_FAILED[] = false
    nothing
end

Base.showable(::MIME"image/png", ::Schematic) = PNG_OUTPUT[] && !PNG_FAILED[]

function Base.show(io::IO, ::MIME"image/png", s::Schematic)
    bytes = try
        to_png(s; scale=PNG_SCALE[])
    catch err
        # never let the PNG copy break a notebook cell: warn once and stop offering it
        PNG_FAILED[] = true
        @warn "SchematicSVG: PNG rendering failed, so schematics will be shown as SVG only" exception = err
        TRANSPARENT_PIXEL
    end
    write(io, bytes)
    nothing
end

# a valid 1×1 transparent PNG, written only if rendering fails
const TRANSPARENT_PIXEL = UInt8[
    0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01, 0x00, 0x00, 0x00, 0x01, 0x08, 0x06, 0x00, 0x00, 0x00, 0x1f, 0x15, 0xc4,
    0x89, 0x00, 0x00, 0x00, 0x0d, 0x49, 0x44, 0x41, 0x54, 0x78, 0x9c, 0x63, 0x00, 0x01, 0x00, 0x00,
    0x05, 0x00, 0x01, 0x0d, 0x0a, 0x2d, 0xb4, 0x00, 0x00, 0x00, 0x00, 0x49, 0x45, 0x4e, 0x44, 0xae,
    0x42, 0x60, 0x82]

"""
    to_png(s::Schematic; scale=1.0) -> Vector{UInt8}

The schematic as PNG file bytes, rasterized from [`to_svg`](@ref). `scale` multiplies the
pixel size (the SVG's `width`×`height`). Save it with `write("figure.png", to_png(s))`.
"""
to_png(s::Schematic; scale::Real=1.0) = svg_to_png(to_svg(s); scale=Float64(scale))

# librsvg's RsvgRectangle
struct RsvgRectangle
    x::Cdouble
    y::Cdouble
    width::Cdouble
    height::Cdouble
end

# GLib's GError: { GQuark domain; gint code; gchar *message; }
struct GError
    domain::UInt32
    code::Cint
    message::Cstring
end

function gerror_message(err::Ptr{GError})
    msg = unsafe_string(unsafe_load(err).message)
    ccall((:g_error_free, libglib), Cvoid, (Ptr{GError},), err)
    msg
end

# cairo_write_func_t: append each chunk to the IOBuffer passed as the closure
function png_write_chunk(closure::Ptr{Cvoid}, data::Ptr{UInt8}, len::Cuint)::Cint
    io = unsafe_pointer_to_objref(closure)::IOBuffer
    unsafe_write(io, data, len)
    return Cint(0)                                   # CAIRO_STATUS_SUCCESS
end

function svg_to_png(svg::AbstractString; scale::Float64=1.0)
    data = Vector{UInt8}(codeunits(svg))
    err = Ref(Ptr{GError}(C_NULL))
    handle = ccall((:rsvg_handle_new_from_data, librsvg), Ptr{Cvoid},
                   (Ptr{UInt8}, Csize_t, Ref{Ptr{GError}}), data, length(data), err)
    handle == C_NULL && error("librsvg could not read the SVG: ", gerror_message(err[]))
    try
        w, h = Ref(0.0), Ref(0.0)
        ok = ccall((:rsvg_handle_get_intrinsic_size_in_pixels, librsvg), Cint,
                   (Ptr{Cvoid}, Ref{Cdouble}, Ref{Cdouble}), handle, w, h)
        ok == 0 && error("the SVG has no size in pixels")
        pw, ph = max(1, ceil(Int, w[] * scale)), max(1, ceil(Int, h[] * scale))
        surface = ccall((:cairo_image_surface_create, libcairo), Ptr{Cvoid},
                        (Cint, Cint, Cint), 0, pw, ph)              # CAIRO_FORMAT_ARGB32
        cr = ccall((:cairo_create, libcairo), Ptr{Cvoid}, (Ptr{Cvoid},), surface)
        try
            viewport = Ref(RsvgRectangle(0, 0, pw, ph))
            ok = ccall((:rsvg_handle_render_document, librsvg), Cint,
                       (Ptr{Cvoid}, Ptr{Cvoid}, Ref{RsvgRectangle}, Ref{Ptr{GError}}),
                       handle, cr, viewport, err)
            ok == 0 && error("librsvg could not render the SVG: ", gerror_message(err[]))
            ccall((:cairo_surface_flush, libcairo), Cvoid, (Ptr{Cvoid},), surface)
            io = IOBuffer()
            writer = @cfunction(png_write_chunk, Cint, (Ptr{Cvoid}, Ptr{UInt8}, Cuint))
            status = GC.@preserve io ccall((:cairo_surface_write_to_png_stream, libcairo), Cint,
                                           (Ptr{Cvoid}, Ptr{Cvoid}, Ptr{Cvoid}),
                                           surface, writer, pointer_from_objref(io))
            status == 0 || error("Cairo could not encode the PNG (status $status)")
            return take!(io)
        finally
            ccall((:cairo_destroy, libcairo), Cvoid, (Ptr{Cvoid},), cr)
            ccall((:cairo_surface_destroy, libcairo), Cvoid, (Ptr{Cvoid},), surface)
        end
    finally
        ccall((:g_object_unref, libgobject), Cvoid, (Ptr{Cvoid},), handle)
    end
end

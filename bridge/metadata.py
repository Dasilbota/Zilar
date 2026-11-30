"""Optional copy of photo metadata from the Lightroom intermediate to the finished file.

Pixels and the ICC profile are written elsewhere; this only adds EXIF/IPTC/XMP afterwards, and
only when the person asked for it. The default (mode "none" and no typed text) never touches a file.
"""

MODES = ("none", "copyright", "no_location", "all")

# Properties that describe the intermediate file itself, not the photograph.
_STRUCTURE = {
    "ImageWidth", "ImageLength", "BitsPerSample", "Compression", "PhotometricInterpretation",
    "StripOffsets", "StripByteCounts", "RowsPerStrip", "SamplesPerPixel", "PlanarConfiguration",
    "TileWidth", "TileLength", "TileOffsets", "TileByteCounts", "SubIFDs", "Orientation",
    "XResolution", "YResolution", "ResolutionUnit", "ExifTag", "GPSTag", "InterColorProfile",
    "ExtraSamples", "SampleFormat", "Predictor", "NewSubfileType", "JPEGInterchangeFormat",
    "JPEGInterchangeFormatLength", "PixelXDimension", "PixelYDimension", "MakerNote",
    "ImageDescription", "Software", "ColorSpace", "ComponentsConfiguration",
}
_COPYRIGHT_KEYS = {"Exif.Image.Copyright", "Exif.Image.Artist"}


def _wanted(key, mode):
    group, tag = key.split(".")[0], key.split(".")[-1]
    if group == "Exif":
        part = key.split(".")[1]
        if part in ("Thumbnail", "Image2", "Image3") or tag in _STRUCTURE or part == "SubImage1":
            return False
        if mode == "copyright":
            return key in _COPYRIGHT_KEYS
        if part == "GPSInfo":
            return mode == "all"
        return True
    if group == "Iptc":
        return mode in ("copyright", "no_location", "all") and (
            mode != "copyright" or key in ("Iptc.Application2.Copyright", "Iptc.Application2.Byline"))\
            and (mode == "all" or "Location" not in tag and "City" not in tag
                 and "Province" not in tag and "Country" not in tag and "Sublocation" not in tag)
    if group == "Xmp":
        if key.startswith(("Xmp.crs.", "Xmp.xmpMM.", "Xmp.photoshop.History")):
            return False
        if tag in ("Orientation", "PixelXDimension", "PixelYDimension", "ImageWidth", "ImageLength",
                   "NativeDigest", "MetadataDate", "ColorSpace", "ComponentsConfiguration"):
            return False
        if mode == "copyright":
            return key in ("Xmp.dc.rights", "Xmp.dc.creator", "Xmp.xmpRights.Marked",
                           "Xmp.xmpRights.WebStatement", "Xmp.xmpRights.UsageTerms")
        if mode == "no_location":
            return not key.startswith(("Xmp.exif.GPS", "Xmp.iptcExt.LocationShown",
                                       "Xmp.photoshop.City", "Xmp.photoshop.State",
                                       "Xmp.photoshop.Country", "Xmp.iptc.Location",
                                       "Xmp.iptc.CountryCode", "Xmp.iptcExt.LocationCreated"))
        return True
    return False


def _read(path):
    import exiv2
    image = exiv2.ImageFactory.open(str(path))
    image.readMetadata()
    return image


def transfer(source, target, mode="none", author="", copyright=""):
    """Add metadata to `target`. Returns the number of properties written."""
    import exiv2
    if mode not in MODES:
        raise ValueError("Unknown metadata mode.")
    author, copyright = (author or "").strip(), (copyright or "").strip()
    if mode == "none" and not author and not copyright:
        return 0
    out = _read(target)
    written = 0
    exif, iptc, xmp = out.exifData(), out.iptcData(), out.xmpData()
    if mode != "none" and source is not None:
        origin = _read(source)
        for store, data in ((exif, origin.exifData()), (iptc, origin.iptcData()), (xmp, origin.xmpData())):
            for datum in data:
                key = datum.key()
                if not _wanted(key, mode):
                    continue
                try:
                    store[key] = datum.toString()
                    written += 1
                except Exception:
                    pass          # a property the target format cannot hold is left out
    for key, text in (("Exif.Image.Artist", author), ("Exif.Image.Copyright", copyright)):
        if text:
            exif[key] = text
            written += 1
    if author:
        xmp["Xmp.dc.creator"] = author
        written += 1
    if copyright:
        xmp["Xmp.dc.rights"] = 'lang="x-default" ' + copyright
        written += 1
    if written:
        out.writeMetadata()
    return written

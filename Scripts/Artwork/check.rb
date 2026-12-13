# frozen_string_literal: true

require "json"
require "zlib"

# Validate every scale without depending on Xcode, an image editor or gems.
module BrandAssets
  module_function

  def entries(path, key)
    JSON.parse(File.read(File.join(path, "Contents.json"))).fetch(key)
  end

  def verify_png(path, width, height, alpha)
    png = File.binread(path)
    raise "not PNG" unless png.start_with?("\x89PNG\r\n\x1a\n".b)
    expected = [width, height, 8, alpha ? 6 : 2, 0, 0, 0]
    raise "expected #{width}×#{height} #{alpha ? 'RGBA' : 'RGB'} 8-bit PNG" unless png[16, 13].unpack("NNCCCCC") == expected
    offset = 8
    compressed = "".b
    ended = false
    while offset + 12 <= png.bytesize
      length, type = png.byteslice(offset, 8).unpack("Na4")
      raise "invalid chunk length" if offset + length + 12 > png.bytesize
      raise "missing IHDR" if offset == 8 && (type != "IHDR" || length != 13)
      crc = png.byteslice(offset + 8 + length, 4).unpack1("N")
      raise "invalid #{type} checksum" unless Zlib.crc32(png.byteslice(offset + 4, 4 + length)) == crc
      compressed << png.byteslice(offset + 8, length) if type == "IDAT"
      offset += 12 + length
      next unless type == "IEND"
      ended = length.zero? && offset == png.bytesize
      break
    end
    raise "missing or invalid IEND" unless ended
    raw = Zlib::Inflate.inflate(compressed)
    stride = width * (alpha ? 4 : 3) + 1
    raise "incomplete image data" unless raw.bytesize == height * stride
    raise "invalid row filter" unless height.times.all? { |row| raw.getbyte(row * stride) <= 4 }
    return unless alpha

    # All five PNG filters preserve an all-zero alpha channel. The first
    # nonzero alpha is encoded relative to zero for any of these filters.
    visible = height.times.any? do |y|
      start = stride * y
      (start + 4).step(start + stride - 1, 4).any? { |i| raw.getbyte(i) != 0 }
    end
    raise "invisible layer" unless visible
  rescue StandardError => e
    raise "#{path} (#{e.message})"
  end

  def verify_images(path, width, height, alpha)
    scans = entries(path, "images").select { |image| image["idiom"] == "tv" }
    scales = width == 1280 ? [1] : [1, 2]
    scales.each do |scale|
      image = scans.find { |item| item["scale"] == "#{scale}x" }
      raise "missing #{scale}x image in #{path}" unless image
      verify_png(File.join(path, image.fetch("filename")), width * scale, height * scale, alpha)
    end
  end

  def verify(path)
    expected = {
      "400x240" => "primary-app-icon", "1280x768" => "primary-app-icon",
      "1920x720" => "top-shelf-image", "2320x720" => "top-shelf-image-wide"
    }
    entries(path, "assets").each do |entry|
      size = entry.fetch("size")
      role = expected.delete(size)
      raise "unexpected tvOS brand entry #{size}" unless role && role == entry["role"] && entry["idiom"] == "tv"
      width, height = size.split("x").map(&:to_i)
      target = File.join(path, entry.fetch("filename"))
      if role == "primary-app-icon"
        layers = entries(target, "layers")
        raise "expected two to five icon layers in #{target}" unless (2..5).cover?(layers.size)
        layers.each_with_index do |layer, i|
          directory = File.join(target, layer.fetch("filename"), "Content.imageset")
          verify_images(directory, width, height, i < layers.length - 1)
        end
      else
        verify_images(target, width, height, false)
      end
    end
    raise "missing tvOS assets #{expected.keys.join(', ')}" unless expected.empty?
  end
end

#!/usr/bin/env ruby
# frozen_string_literal: true

# Optional authoring command. The tvOS app and web client use checked-in exports.
require "fileutils"
require "json"
require "open3"

CATALOG = File.expand_path("../../RAYN/Resources/Assets.xcassets/AppIcon.brandassets", __dir__)
LAYERS = %w[Foreground Sun Background].freeze # front to back in the image stack

def write_set(path, data)
  FileUtils.mkdir_p(path)
  info = { "info" => { "author" => "xcode", "version" => 1 } }
  File.write(File.join(path, "Contents.json"), JSON.pretty_generate(data.merge(info), space_before: " ") + "\n")
end

def png(source, filename, width, layer: nil, area: nil)
  mode = layer && layer != "Background" ? "RGBA_8" : "RGB_8"
  options = [
    ENV.fetch("INKSCAPE", "inkscape"), File.join(__dir__, source),
    "--export-filename=#{filename}", "--export-width=#{width}", "--export-png-color-mode=#{mode}",
    area ? "--export-area=#{area}" : "--export-area-page"
  ]
  options.push("--export-id=#{layer}", "--export-id-only") if layer
  _, error, result = Open3.capture3(*options)
  abort "#{filename} export failed\n#{error}" unless result.success?
end

def images(path, basename, scales)
  entries = scales.map do |scale|
    filename = "#{basename}#{scale == 2 ? '@2x' : ''}.png"
    { "filename" => filename, "idiom" => "tv", "scale" => "#{scale}x" }
  end
  write_set(path, "images" => entries)
  entries.zip(scales).each do |entry, scale|
    yield File.join(path, entry.fetch("filename")), scale
  end
end

def icon(size, width, scales)
  name = "App Icon - #{size}.imagestack"
  root = File.join(CATALOG, name)
  layers = LAYERS.map { |id| { "filename" => "#{id}.imagestacklayer" } }
  write_set(root, "layers" => layers)
  LAYERS.each do |id|
    layer = File.join(root, "#{id}.imagestacklayer")
    write_set(layer, {})
    images(File.join(layer, "Content.imageset"), "icon-#{size.downcase}-#{id.downcase}", scales) do |file, scale|
      png("Icon.svg", file, width * scale, layer: id)
    end
  end
  { "filename" => name, "idiom" => "tv", "role" => "primary-app-icon", "size" => "#{width}x#{width * 3 / 5}" }
end

def shelf(wide)
  name = "Top Shelf Image#{wide ? ' Wide' : ''}.imageset"
  width = wide ? 2320 : 1920
  role = wide ? "top-shelf-image-wide" : "top-shelf-image"
  images(File.join(CATALOG, name), role, [1, 2]) do |file, scale|
    png("TopShelf.svg", file, width * scale, area: wide ? nil : "200:0:2120:720")
  end
  { "filename" => name, "idiom" => "tv", "role" => role, "size" => "#{width}x720" }
end

def web_icons
  folder = File.expand_path("../../Web/assets", __dir__)
  # Let the system mask the opaque square. Keep all three rain strokes
  # inside the central 80% circle even when the launcher uses a round mask.
  [180, 192, 512].each do |size|
    png("Icon.svg", File.join(folder, "icon-#{size}.png"), size, area: "80:0:320:240")
  end
  # A slightly tighter crop keeps the silhouette readable in browser tabs.
  icon = File.read(File.join(__dir__, "Icon.svg"))
  header, delimiter, groups = icon.partition("    </defs>\n")
  abort "Missing icon definitions" if delimiter.empty?
  abort "Unexpected icon size" unless header.sub!(/width="400" height="240" viewBox="0 0 400 240"/, 'viewBox="100 20 200 200"')
  header << "        <clipPath id=\"round\"><rect x=\"100\" y=\"20\" width=\"200\" height=\"200\" rx=\"44\"/></clipPath>\n"
  File.open(File.join(folder, "icon.svg"), "w") do |output|
    output << header << delimiter << "    <g clip-path=\"url(#round)\">\n"
    groups.partition("</svg>").first.each_line { |line| output << "    " << line }
    output << "    </g>\n</svg>\n"
  end
end

assets = [icon("Large", 1280, [1]), icon("Small", 400, [1, 2]), shelf(true), shelf(false)]
write_set(CATALOG, "assets" => assets)
web_icons
puts "Exported #{assets.count} tvOS brand assets and four web icons from Icon.svg and TopShelf.svg."

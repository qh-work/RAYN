#!/usr/bin/env ruby
# frozen_string_literal: true

# No Xcode gems needed. macOS and the official Swift Linux distribution
# both ship plutil with support for reading OpenStep property lists.
require "json"
require "open3"
require "pathname"
require_relative "Artwork/check"

Dir.chdir(File.expand_path("..", __dir__))
PROJECT = "RAYN.xcodeproj"
TARGETS = %w[RAYN RAYNTests RAYNUITests].freeze

def plist(path)
  data, errors, status = Open3.capture3("plutil", "-convert", "json", "-o", "-", "--", path)
  abort "#{path} did not parse. #{errors.strip}" unless status.success?
  JSON.parse(data)
end

# Resolve references through their real parent groups. Two matching file
# names in different groups do not imply that the right file is in a target.
def collect_paths(objects, id, base, paths, ancestors = [])
  abort "Group cycle at #{id}" if ancestors.include?(id)

  item = objects.fetch(id)
  path = Pathname.new(item["sourceTree"] == "SOURCE_ROOT" ? "." : base).join(item.fetch("path", "")).cleanpath
  case item["isa"]
  when "PBXGroup"
    item.fetch("children").each { |child| collect_paths(objects, child, path, paths, ancestors + [id]) }
  when "PBXFileReference"
    return if %w[BUILT_PRODUCTS_DIR SDKROOT].include?(item["sourceTree"])
    abort "#{id} belongs to multiple groups" if paths.key?(id)

    paths[id] = path.to_s
  end
end

def member_paths(objects, paths, target, kind)
  phases = target.fetch("buildPhases").map { |id| objects.fetch(id) }
  phase = phases.select { |p| p["isa"] == kind }
  abort "#{target['name']} must have exactly one #{kind}" unless phase.length == 1

  phase.first.fetch("files").map do |id|
    ref = objects.fetch(id).fetch("fileRef")
    paths.fetch(ref) { abort "#{target['name']} has an ungrouped build reference #{ref}" }
  end
end

def check_members(name, actual, expected, errors)
  duplicates = actual.group_by(&:itself).select { |_, files| files.length > 1 }.keys
  duplicates.each { |file| errors << "#{name} duplicates #{file}" }
  (expected - actual).each { |file| errors << "#{name} is missing #{file}" }
  (actual - expected).each { |file| errors << "#{name} has unexpected or missing file #{file}" }
end

def check_catalog(path, errors)
  begin
    BrandAssets.verify(File.join(path, "AppIcon.brandassets"))
  rescue StandardError => e
    errors << "tvOS artwork error: #{e.message}"
  end
  ([path] + Dir.glob("#{path}/**/*.{brandassets,imageset,imagestack,imagestacklayer,dataset}")).each do |group|
    errors << "#{group} is missing Contents.json" unless File.file?(File.join(group, "Contents.json"))
  end
  metadata = File.join(path, "WeatherAtlas.dataset", "Contents.json")
  if File.file?(metadata)
    entries = JSON.parse(File.read(metadata)).fetch("data", [])
    linked = entries.any? { |item| item["filename"] == "WeatherAtlas.bin" && item["idiom"] == "universal" }
    errors << "#{metadata} needs a universal WeatherAtlas.bin entry" unless linked
  else
    errors << "#{metadata} is required for the city map"
  end
  Dir.glob("#{path}/**/Contents.json").each do |entry|
    metadata = JSON.parse(File.read(entry))
    %w[images layers assets data].each do |key|
      metadata.fetch(key, []).each do |item|
        next unless item["filename"]

        filename = File.join(File.dirname(entry), item["filename"])
        unless File.directory?(filename) || (File.file?(filename) && File.size?(filename))
          errors << "#{entry} references a missing or empty asset #{filename}"
        end
      end
    end
  end
end

begin
  scheme = "#{PROJECT}/xcshareddata/xcschemes/RAYN.xcscheme"
  abort "Missing shared Xcode scheme #{scheme}" unless File.file?(scheme) && File.size?(scheme)
  project = plist("#{PROJECT}/project.pbxproj")
  objects = project.fetch("objects")
  root = objects.fetch(project.fetch("rootObject"))
  paths = {}
  collect_paths(objects, root.fetch("mainGroup"), ".", paths)
  app = File.read("RAYN/App/AppConfiguration.swift")
  versions = {
    "MARKETING_VERSION" => app[/\bstatic let marketingVersion\s*=\s*"([^"]+)"/, 1],
    "CURRENT_PROJECT_VERSION" => app[/\bstatic let buildNumber\s*=\s*"([^"]+)"/, 1],
    "INFOPLIST_KEY_CFBundleDisplayName" => app[/\bstatic let displayName\s*=\s*"([^"]+)"/, 1]
  }
  errors = []
  project_configs = objects.fetch(root.fetch("buildConfigurationList")).fetch("buildConfigurations")
  project_defaults = project_configs.map { |ref| objects.fetch(ref) }.to_h do |config|
    [config.fetch("name"), config.fetch("buildSettings")]
  end
  targets = root.fetch("targets").map { |ref| objects.fetch(ref) }
  count = 0
  TARGETS.each do |name|
    target = targets.find { |t| t["isa"] == "PBXNativeTarget" && t["name"] == name }
    abort "Missing native target #{name}" unless target
    sources = member_paths(objects, paths, target, "PBXSourcesBuildPhase")
    check_members("#{name} sources", sources, Dir.glob("#{name}/**/*.{swift,metal}"), errors)
    count += sources.count
    resources = member_paths(objects, paths, target, "PBXResourcesBuildPhase")
    check_members("#{name} resources", resources, Dir.glob("#{name}/Resources/*"), errors)
    resources.grep(/\.xcassets\z/).each { |path| check_catalog(path, errors) }
    resources.grep(/\.xcprivacy\z/).each { |path| plist(path) }

    config_list = objects.fetch(target.fetch("buildConfigurationList"))
    configs = config_list.fetch("buildConfigurations").map { |ref| objects.fetch(ref) }
    %w[Debug Release].each do |configuration|
      config = configs.find { |c| c["name"] == configuration }
      abort "Missing #{name} #{configuration}" unless config
      defaults = project_defaults.fetch(configuration)
      settings = defaults.merge(config.fetch("buildSettings"))
      errors << "#{name} #{configuration} must use the tvOS SDK" unless settings["SDKROOT"] == "appletvos"
      if settings["TVOS_DEPLOYMENT_TARGET"] != defaults.fetch("TVOS_DEPLOYMENT_TARGET")
        errors << "#{name} #{configuration} deployment target differs from the project"
      end
      next unless name == "RAYN"

      versions.each do |key, value|
        errors << "#{configuration} #{key} differs from AppConfiguration.swift" unless value && settings[key].to_s == value
      end
      icons = settings.fetch("ASSETCATALOG_COMPILER_APPICON_NAME")
      unless resources.any? { |path| File.directory?(File.join(path, "#{icons}.brandassets")) }
        errors << "#{configuration} missing Apple TV icon #{icons}"
      end
    end
  end
  abort errors.join("\n") unless errors.empty?
  puts "Verified #{count} source memberships across #{TARGETS.length} targets, resources and app version " \
       "#{versions['MARKETING_VERSION']} (#{versions['CURRENT_PROJECT_VERSION']})."
rescue KeyError, JSON::ParserError, Errno::ENOENT => error
  abort "Project validation failed. #{error.message}"
end

#!/usr/bin/env ruby
# frozen_string_literal: true

# Reads xcrun simctl list --json on stdin. Emit a single machine-readable
# record. Do not print the simulator inventory, which can contain user names.
require "json"

def available?(item)
  item["isAvailable"] != false && !item["availability"].to_s.match?(/unavailable/i)
end

def four_k?(item)
  name = item["deviceTypeIdentifier"] || item["identifier"] || item["name"]
  name.to_s.match?(/Apple[ -]TV[ -]4K/i)
end

def display_rank(item)
  type = item["deviceTypeIdentifier"] || item["identifier"] || item["name"]
  [type.to_s.include?("1080") ? 1 : 0, type.to_s.match?(/3rd|third/i) ? 0 : 1]
end

def supported_on?(device_type, runtime)
  parts = runtime.fetch("version").split(".").map(&:to_i)
  encoded = (parts[0] << 16) + (parts[1].to_i << 8) + parts[2].to_i
  encoded.between?(device_type.fetch("minRuntimeVersion", 0), device_type.fetch("maxRuntimeVersion", 0xffffffff))
end

begin
  inventory = JSON.parse($stdin.read)
  runtimes = inventory.fetch("runtimes").select do |runtime|
    runtime.fetch("identifier").match?(/\Acom\.apple\.CoreSimulator\.SimRuntime\.tvOS-27(?:-|\z)/) &&
      available?(runtime)
  end.sort_by { |r| r.fetch("version").split(".").map(&:to_i) }.reverse
  abort "没有可用的 tvOS 27 模拟器运行时。请在 Xcode → Settings → Components 安装 tvOS 27。" if runtimes.empty?

  unless ARGV.include?("--fresh")
    runtimes.each do |runtime|
      devices = inventory.fetch("devices").fetch(runtime["identifier"], [])
      device = devices.select { |d| four_k?(d) && available?(d) }.min_by do |d|
        display_rank(d) + [d["state"] == "Booted" ? 0 : 1]
      end
      next unless device

      puts ["existing", runtime["version"], runtime["identifier"], device.fetch("udid")].join("\t")
      exit
    end
  end

  runtimes.each do |runtime|
    types = runtime["supportedDeviceTypes"]
    types = inventory.fetch("devicetypes") if types.nil? || types.empty?
    device = types.select { |d| four_k?(d) && supported_on?(d, runtime) }.min_by { |d| display_rank(d) }
    next unless device

    puts ["create", runtime["version"], runtime["identifier"], device.fetch("identifier")].join("\t")
    exit
  end
  abort "没有兼容的 Apple TV 4K 设备类型。请检查 Xcode 的 tvOS 模拟器组件。"
rescue JSON::ParserError, KeyError => error
  abort "simctl 清单无效。请先在 Xcode 检查模拟器状态。#{error.class}"
end

#!/usr/bin/env ruby
# frozen_string_literal: true

# Offline smoke checks for the Mac launcher. Never invoke Xcode, access the
# user's simulator inventory, or run a cleanup against a real simulator.
require "fileutils"
require "json"
require "open3"
require "rbconfig"
require "tmpdir"

Dir.mktmpdir("RAYN verification ") do |root|
  FileUtils.mkdir_p(%w[bin Scripts RAYN.xcodeproj].map { |dir| File.join(root, dir) })
  scripts = File.expand_path("..", __dir__)
  %w[verify-mac.command select-tvos-simulator.rb].each do |name|
    FileUtils.cp(File.join(scripts, name), File.join(root, "Scripts"))
  end
  %w[RAYN.xcodeproj/project.pbxproj Scripts/check-project.rb Scripts/validate-localizations.rb
     Scripts/validate-core.sh Scripts/validate-live-providers.sh].each { |name| FileUtils.touch(File.join(root, name)) }

  bin = File.join(root, "bin")
  File.symlink(ENV.fetch("RUBY", RbConfig.ruby), File.join(bin, "ruby"))
  mock = File.join(bin, "mock")
  File.write(mock, <<~'SH')
    #!/bin/sh
    tool=$(basename "$0")
    echo "$tool $*" >> "$TRACE"
    case "$tool $*" in
      "uname -s") echo Darwin ;;
      "xcodebuild -version") echo "Xcode 27.0" ;;
      "xcodebuild -checkFirstLaunchStatus") ;;
      "xcodebuild -project"*" build") [ "$FAIL" != build ] ;;
      "xcodebuild -project"*" test") [ "$FAIL" != test ] ;;
      "xcrun --sdk"*) echo 27.0 ;;
      "xcrun simctl list --json") echo "$INVENTORY" ;;
      "xcrun simctl create "*) echo "$NEW" ;;
      "xcrun simctl shutdown $NEW"|"xcrun simctl delete $NEW") ;;
      "xcrun xcresulttool get "*)
        echo "{\"passedTests\":$PASSED,\"failedTests\":0,\"skippedTests\":0}" ;;
      *) exit 42 ;;
    esac
  SH
  File.chmod(0o700, mock)
  %w[uname xcrun xcodebuild plutil open xcode-select].each { |tool| File.symlink(mock, File.join(bin, tool)) }
  runtime = "com.apple.CoreSimulator.SimRuntime.tvOS-27-0"
  type = "com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K"
  existing = "AAAAAAAA-BBBB-CCCC-DDDD-000000000001"
  owned = "BBBBBBBB-BBBB-CCCC-DDDD-000000000002"
  device = { deviceTypeIdentifier: type, udid: existing, isAvailable: true }
  trace = File.join(root, "trace")
  check = lambda do |name, devices, args: [], fail_at: "", passed: 1, success: true, expect: [], reject: []|
    inventory = { runtimes: [{ identifier: runtime, version: "27.0" }],
                  devicetypes: [{ identifier: type }], devices: { runtime => devices } }
    env = { "PATH" => "#{bin}:/usr/bin:/bin", "TRACE" => trace, "INVENTORY" => inventory.to_json,
            "NEW" => owned, "FAIL" => fail_at, "PASSED" => passed.to_s }
    File.write(trace, "")
    out, err, result = Open3.capture3(env, "/bin/bash", File.join(root, "Scripts/verify-mac.command"), *args)
    calls = File.read(trace)
    reject += ["simctl shutdown #{existing}", "simctl delete #{existing}"]
    unless result.success? == success && expect.all? { |s| calls.include?(s) } && reject.none? { |s| calls.include?(s) }
      abort "#{name} failed\n#{out}#{err}#{calls}"
    end
    puts "PASS #{name}"
  end
  check.call("Reuse 4K simulator without extras", [device],
             expect: ["id=#{existing}", "CODE_SIGNING_ALLOWED=NO", "-only-testing:RAYNTests test"],
             reject: ["simctl create", "simctl delete", "RAYNUITests", "simctl launch"])
  check.call("Leave existing simulator alone after failure", [device], fail_at: "build", success: false,
             expect: ["id=#{existing}"], reject: ["simctl delete"])
  check.call("Remove only the temporary device after failure", [], fail_at: "test", success: false,
             expect: ["id=#{owned}", "simctl shutdown #{owned}", "simctl delete #{owned}"])
  check.call("Isolate screenshots even on failed builds", [device], args: ["--screenshot"], fail_at: "build",
             success: false, expect: ["id=#{owned}", "simctl delete #{owned}"], reject: [existing])
  check.call("Reject a green run with no executed tests", [device], passed: 0, success: false,
             expect: ["xcresulttool get test-results summary"])
  check.call("Reject nonpublic locations before launch", [device], args: ["--run", "--city", "private"],
             success: false, reject: ["xcodebuild", "simctl"])
end

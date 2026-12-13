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
     Scripts/validate-core.sh].each { |name| FileUtils.touch(File.join(root, name)) }
  File.write(File.join(root, "Scripts/validate-live-providers.sh"), 'echo live-providers >> "$TRACE"')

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
      "xcodebuild -project"*" test")
        [ "$FAIL" != test ] || exit 1
        [ "$FAIL" != missing_bundle ] || exit 0
        while [ "$#" -gt 1 ] && [ "$1" != -resultBundlePath ]; do shift; done
        case "$2" in
          .build/verify-mac.*/*.xcresult) mkdir -p "$2" ;;
          *) exit 42 ;;
        esac ;;
      "xcrun --sdk"*) echo 27.0 ;;
      "xcrun simctl list --json") echo "$INVENTORY" ;;
      "xcrun simctl create "*) echo "$NEW" ;;
      "xcrun simctl shutdown $NEW"|"xcrun simctl delete $NEW") ;;
      "xcrun xcresulttool get "*"UI.xcresult")
        [ "$FAIL" != ui_summary ] || exit 1
        echo "{\"passedTests\":$PASSED,\"failedTests\":0,\"skippedTests\":$UI_SKIPPED}" ;;
      "xcrun xcresulttool get "*"Unit.xcresult")
        [ "$FAIL" != unit_summary ] || exit 1
        printf '%s' "$UNIT_SUMMARY" ;;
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
  check = lambda do |name, devices, args: [], fail_at: "", passed: 1, ui_skipped: 0, unit_summary: nil,
                     success: true, expect: [], reject: [], message: ""|
    inventory = { runtimes: [{ identifier: runtime, version: "27.0" }],
                  devicetypes: [{ identifier: type }], devices: { runtime => devices } }
    env = { "PATH" => "#{bin}:/usr/bin:/bin", "TRACE" => trace, "INVENTORY" => inventory.to_json,
            "NEW" => owned, "FAIL" => fail_at, "PASSED" => passed.to_s, "UI_SKIPPED" => ui_skipped.to_s,
            "UNIT_SUMMARY" => unit_summary || { passedTests: passed, failedTests: 0, skippedTests: 0 }.to_json }
    File.write(trace, "")
    out, err, result = Open3.capture3(env, "/bin/bash", File.join(root, "Scripts/verify-mac.command"), *args)
    calls = File.read(trace)
    reject += ["simctl shutdown #{existing}", "simctl delete #{existing}"]
    reject << "live-providers" unless args.include?("--live")
    unless result.success? == success && err.b.include?(message.b) &&
           expect.all? { |s| calls.include?(s) } && reject.none? { |s| calls.include?(s) }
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
  check.call("Reject missing unit result bundle", [device], args: ["--ui"], fail_at: "missing_bundle",
             success: false, reject: ["xcresulttool", "RAYNUITests"], message: "未找到单元测试结果包")
  check.call("Reject unreadable unit result bundle", [device], args: ["--ui"], fail_at: "unit_summary",
             success: false, expect: ["xcresulttool"], reject: ["RAYNUITests"], message: "无法核实单元测试结果")
  {
    "empty output" => "",
    "truncated JSON" => '{"passedTests":1,',
    "missing counts" => '{"passedTests":1,"failedTests":0}',
    "fractional counts" => '{"passedTests":1,"failedTests":0.5,"skippedTests":0}',
    "negative counts" => '{"passedTests":1,"failedTests":0,"skippedTests":-1}'
  }.each do |problem, summary|
    check.call("Reject unit summary with #{problem}", [device], args: ["--ui"], unit_summary: summary,
               success: false, expect: ["xcresulttool"], reject: ["RAYNUITests"], message: "无法核实单元测试结果")
  end
  check.call("Run offline UI tests in Debug", [device], args: ["--ui"],
             expect: ["-configuration Debug", "-only-testing:RAYNUITests test", "UI.xcresult"],
             reject: ["simctl launch"])
  check.call("Reject skipped UI tests even when other tests passed", [device], args: ["--ui"],
             ui_skipped: 1, success: false, expect: ["UI.xcresult"])
  check.call("Reject unreadable UI test results", [device], args: ["--ui"],
             fail_at: "ui_summary", success: false, expect: ["UI.xcresult"])
  check.call("Reject nonpublic locations before launch", [device], args: ["--run", "--city", "private"],
             success: false, reject: ["xcodebuild", "simctl"])
end

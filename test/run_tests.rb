# frozen_string_literal: true

# 由 SketchUp 以 `-RubyStartup` 加载的自动化测试入口。
# 测试在真实 SketchUp 内置 Ruby 与 Geom 环境中运行，结果写入文件供 tools/test.ps1 读取。
root = File.expand_path('..', __dir__)
out_path = ENV['SU_DOOR_TEST_OUT'] || File.join(root, 'tmp', 'test_result.txt')

def write_result(path, text)
  File.open(path, 'w:UTF-8') { |f| f.write(text) }
end

begin
  require File.join(root, 'su_door', 'version')
  require File.join(root, 'su_door', 'params')
  require File.join(root, 'su_door', 'pick_geometry')
  require File.join(root, 'su_door', 'layout')
  require File.join(root, 'su_door', 'space')
  require File.join(root, 'su_door', 'config_store')
  require File.join(root, 'su_door', 'builder')

  Dir[File.join(__dir__, '*_test.rb')].sort.each { |file| require file }

  failed = SuDoorTest.failed.size
  summary = SuDoorTest.report
  write_result(out_path, "#{summary}\nRESULT: #{failed.zero? ? 'PASS' : 'FAIL'}\n")
rescue Exception => e # rubocop:disable Lint/RescueException
  write_result(out_path, "RUNNER ERROR: #{e.class}: #{e.message}\n#{(e.backtrace || []).first(12)&.join("\n")}\nRESULT: ERROR\n")
ensure
  Sketchup.quit
end

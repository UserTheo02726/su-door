# frozen_string_literal: true

# 独立 Ruby 入口。宿主汇总入口也运行同一组用例。
require_relative 'params_layout_test'
require_relative 'params_length_test'
require_relative 'session_test'
require_relative 'config_store_test'

puts SuDoorTest.report
exit(SuDoorTest.failed.empty?)

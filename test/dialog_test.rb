# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/main'

T = SuDoorTest unless defined?(T)

T.test('命名约定：对外标识统一使用 su-door') do
  T.assert_equal('su-door 柜门生成', SuDoor::EXTENSION_NAME)
  T.assert_equal('su-door', SuDoor::SECTION)
  T.assert_equal('su-door', SuDoor::Builder::DICT)
  T.assert_equal('su-door 门板', SuDoor::Builder::DOOR_MATERIAL)
  T.assert_equal('su-door 板件', SuDoor::Builder::BOARD_MATERIAL)
end

T.test('入口装配：主模块注册三条拾取命令、工具栏和本地图标') do
  T.assert(SuDoor::Main.setup?, 'Main 应在加载后完成装配')
  T.assert_equal(%i[face two_points three_points].sort, SuDoor::Main.commands.keys.sort)
  SuDoor::Main.commands.each_value do |command|
    T.assert(command.is_a?(UI::Command), '每个拾取入口应为 UI::Command')
    T.assert(!command.small_icon.to_s.empty? && File.exist?(command.small_icon), '24px 图标应存在')
    T.assert(!command.large_icon.to_s.empty? && File.exist?(command.large_icon), '32px 图标应存在')
    [command.small_icon, command.large_icon].each do |icon|
      T.assert_equal("\x89PNG\r\n\x1A\n".b, File.binread(icon, 8), "#{icon} 应为有效 PNG")
    end
  end
  T.assert(SuDoor::Main.toolbar.is_a?(UI::Toolbar), '应注册工具栏')
  T.assert_equal(3, SuDoor::Main.toolbar.count)
  T.assert(SuDoor::Main.submenu, '应注册扩展子菜单')
end

T.test('入口装配：重复 setup 不重复注册命令，start_pick 启动对应拾取工具') do
  before = SuDoor::Main.commands.object_id
  SuDoor::Main.setup
  T.assert_equal(before, SuDoor::Main.commands.object_id, '重复 setup 应直接返回')

  model = Sketchup.active_model
  T.assert(SuDoor::Main.start_pick(:face), '应成功启动选面工具')
  T.assert(SuDoor::Main.active_tool.is_a?(SuDoor::PickTool), '应持有 PickTool 实例')
  T.assert_raises(ArgumentError) { SuDoor::PickTool.new(:invalid) }
  model.select_tool(nil)
end

T.test('参数面板会话：状态载荷可 JSON 序列化且包含画板、参数、布局与配置列表') do
  space = T.frame_space(764.0, 1084.0, depth_forward_mm: 580.0, depth_reverse_mm: nil)
  session = SuDoor::DialogController::Session.new(space)
  params = SuDoor::Params.build(space, prefs: { 'cols' => 3, 'rows' => 2 }, depth: 580.0)
  layout = SuDoor::Layout.compute(space, params)
  session.instance_variable_set(:@params, params)
  session.instance_variable_set(:@layout, layout)

  payload = session.send(:state_payload, 7)
  json = JSON.generate(payload)
  parsed = JSON.parse(json)
  T.assert_equal(7, parsed['seq'])
  T.assert_equal('two_points', parsed['space']['mode'])
  T.assert_equal('两点', parsed['space']['mode_label'])
  T.assert_in_delta(764.0, parsed['space']['width_mm'], 0.01)
  T.assert_in_delta(1084.0, parsed['space']['height_mm'], 0.01)
  T.assert_in_delta(580.0, parsed['space']['default_depth_forward_mm'], 0.01)
  T.assert_in_delta(550.0, parsed['space']['default_depth_reverse_mm'], 0.01)
  T.assert_equal(4, parsed['space']['corners_mm'].size)
  T.assert_equal(3, parsed['params']['cols'])
  T.assert_equal(2, parsed['params']['rows'])
  T.assert(parsed['layout']['ok'], '布局应有效')
  T.assert_equal(6, parsed['layout']['summary']['counts']['doors'])
  T.assert(parsed['configs'].is_a?(Array), '配置列表应为数组')
  T.assert_equal(SuDoor::VERSION, parsed['app']['version'])

  # 未附着 HtmlDialog 时发送脚本应为空操作，不抛出异常
  session.send(:handle_dialog_ready)
end

T.test('参数面板会话：recompute 校正参数，set_length 调整列宽，非法输入不破坏状态') do
  space = T.frame_space(764.0, 1084.0, depth_forward_mm: 580.0)
  session = SuDoor::DialogController::Session.new(space)
  base = SuDoor::Params.build(space, prefs: { 'cols' => 3, 'rows' => 1 }, depth: 580.0)

  raw = base.merge('cols' => 3, 'rows' => 1, 'col_widths' => [], 'row_heights' => [])
  session.send(:handle_recompute, { 'seq' => 1, 'params' => raw })
  T.assert_equal(3, session.params['cols'])
  T.assert_equal(3, session.params['col_widths'].size)
  T.assert_in_delta(764.0, T.total(session.params['col_widths']), 1e-6)
  T.assert(session.layout[:ok], session.layout[:errors].join('；'))

  session.send(:handle_set_length, {
    'seq' => 2, 'params' => session.params, 'kind' => 'col', 'index' => 0, 'value' => 300.0
  })
  T.assert_in_delta(300.0, session.params['col_widths'][0], 1e-6)
  T.assert_in_delta(764.0, T.total(session.params['col_widths']), 1e-6)
  T.assert_in_delta(232.0, session.params['col_widths'][1], 1e-6)

  # 非法数值应保留原参数不变（夹取/忽略由 redistribute_length 决定）
  before = session.params['col_widths'].dup
  session.send(:handle_set_length, {
    'seq' => 3, 'params' => session.params, 'kind' => 'col', 'index' => 0, 'value' => 'abc'
  })
  T.assert_equal(before, session.params['col_widths'])
  T.assert_in_delta(764.0, T.total(session.params['col_widths']), 1e-6)

  # 行高调整：单行直接占满净高
  session.send(:handle_set_length, {
    'seq' => 4, 'params' => session.params, 'kind' => 'row', 'index' => 0, 'value' => 500.0
  })
  T.assert_equal([1084.0], session.params['row_heights'])
end

T.test('参数面板会话：布局无效时确认生成被拒绝且不标记为生成中') do
  model = Sketchup.active_model
  space = T.frame_space(764.0, 1084.0)
  session = SuDoor::DialogController::Session.new(space)
  params = SuDoor::Params.build(space, prefs: { 'cols' => 2, 'rows' => 1 }, depth: 580.0)
  params['door_thickness'] = 0.0
  params = SuDoor::Params.normalize(params, space)

  before = model.entities.grep(Sketchup::Group).size
  session.send(:handle_confirm, { 'seq' => 5, 'params' => params })
  T.assert(!session.layout[:ok], '门板厚度为 0 时布局应无效')
  T.assert_equal(false, session.instance_variable_get(:@generating), '校验失败后不应停留在生成中状态')
  T.assert_equal(before, model.entities.grep(Sketchup::Group).size, '校验失败不应改动模型')
end

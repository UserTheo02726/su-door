# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/main'


T.test('命名约定：对外标识统一使用 su-door') do
  T.assert_equal('su-door 柜门生成', SuDoor::EXTENSION_NAME)
  T.assert_equal('su-door', SuDoor::SECTION)
  T.assert_equal('su-door', SuDoor::Builder::DICT)
  T.assert_equal('su-door 门板', SuDoor::Builder::DOOR_MATERIAL)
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

def panel_request(panel, seq, revision, type, **args)
  intent = args.transform_keys(&:to_s).merge('type' => type)
  panel.request('seq' => seq, 'revision' => revision, 'intent' => intent)
end

T.test('预览、翻转、显式保存与取消均不写模型，新命令不继承上次参数') do
  model = Sketchup.active_model
  before = [model.entities.size, model.materials.size, model.layers.size]
  store = SuDoorMemoryStore.new
  store.write('su-door', 'last_params', '{"cols":9,"door_thickness":88}')
  panel = SuDoor::DialogController::Panel.new(T.region, store: store)
  begin
    initial = panel_request(panel, 1, 0, 'set', field: 'offset', value: 2)
    T.assert_equal(2, initial['state']['layout']['count'])
    T.assert_equal(18.0, initial['state']['params']['door_thickness'])
    T.assert_equal(initial, JSON.parse(JSON.generate(initial)))
    panel_request(panel, 2, 1, 'flip')
    panel_request(panel, 3, 2, 'save_config', name: '测试')
    saved = SuDoor::ConfigStore.load_config('测试', store: store)
    T.assert_equal(2.0, saved['offset'])
    T.assert_equal(SuDoor::Params::CONFIG_KEYS.sort, saved.keys.sort)
    panel_request(panel, 4, 2, 'set', field: 'offset', value: 7)
    T.assert_equal(2.0, SuDoor::ConfigStore.load_config('测试', store: store)['offset'])
  ensure
    panel.close
  end
  T.assert_equal(nil, panel_request(panel, 5, 3, 'generate', count: 2))
  T.assert_equal(before, [model.entities.size, model.materials.size, model.layers.size])
  T.assert_equal('{"cols":9,"door_thickness":88}', store.read('su-door', 'last_params', nil))
end

T.test('拒绝重复、旧版本请求和未纠正的错误输入，保留有效布局') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    result = panel_request(panel, 1, 0, 'set', field: 'cols', value: 3)
    T.assert_equal(1, result['state']['revision'])
    T.assert_equal(nil, panel_request(panel, 1, 1, 'flip'))
    stale = panel_request(panel, 2, 0, 'generate', count: 3)
    T.assert_equal('stale', stale['error']['code'])
    bad = panel_request(panel, 3, 1, 'set', field: 'door_thickness', value: 0)
    T.assert_equal('positive', bad['error']['code'])
    T.assert_equal(result['state'], bad['state'])
    T.assert_equal('invalid', panel_request(panel, 4, 1, 'generate', count: 3)['error']['code'])
    panel_request(panel, 5, 1, 'discard', key: 'door_thickness')
    T.assert_equal('count', panel_request(panel, 6, 1, 'generate', count: 2)['error']['code'])
  ensure
    panel.close
  end
end

T.test('应用配置的基准确认无法绕过，可取消后重试') do
  store = SuDoorMemoryStore.new
  SuDoor::ConfigStore.save_config('旧配置', { 'mount' => 'inset' }, store: store)
  panel = SuDoor::DialogController::Panel.new(T.region, store: store)
  begin
    result = panel_request(panel, 1, 0, 'load_config', name: '旧配置', confirmed: true)
    T.assert_equal('confirm_basis', result['error']['code'])
    T.assert_equal('pending', panel_request(panel, 2, 0, 'generate', count: 2)['error']['code'])
    T.assert_equal('outer', panel_request(panel, 3, 0, 'dismiss')['state']['params']['basis'])
    panel_request(panel, 4, 0, 'load_config', name: '旧配置')
    T.assert_equal('inset', panel_request(panel, 5, 0, 'accept')['state']['params']['mount'])
  ensure
    panel.close
  end
end

T.test('生成只接受当前快照，成功后重复点击不再创建实体') do
  model = Sketchup.active_model
  before = model.entities.size
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    result = panel_request(panel, 1, 0, 'generate', count: 2, params: { 'cols' => 8 })
    T.assert_equal(nil, result)
    panel_request(panel, 2, 0, 'generate', count: 2)
    T.assert_equal(before + 2, model.entities.size)
  ensure
    panel.close
    Sketchup.undo if model.entities.size > before
  end
end

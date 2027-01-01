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

T.test('入口装配：菜单与工具栏共用一条命令及本地图标') do
  command = SuDoor::Main.command
  T.assert(command.is_a?(UI::Command))
  [command.small_icon, command.large_icon].each do |icon|
    T.assert_equal("\x89PNG\r\n\x1A\n".b, File.binread(icon, 8))
  end
  T.assert_equal(1, SuDoor::Main.toolbar.count)
  SuDoor::Main.setup
  T.assert(command.equal?(SuDoor::Main.command))
end

T.test('拾取中按 Tab 清空未完成的点，依次循环三种方式') do
  model = Sketchup.active_model
  T.assert(SuDoor::Main.start_pick)
  tool = SuDoor::Main.active_tool
  T.assert(tool.is_a?(SuDoor::PickTool))
  T.assert_raises(ArgumentError) { SuDoor::PickTool.new(:invalid) }
  %i[two_points three_points face].each do |mode|
    tool.instance_variable_get(:@points) << T.mm_point(0, 0, 0)
    T.assert(tool.onKeyDown(9, 1, 0, model.active_view))
    T.assert_equal(mode, tool.instance_variable_get(:@mode))
    T.assert_equal([], tool.instance_variable_get(:@points))
  end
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

T.test('重新拾取取消后面板仍可编辑，失败不切换原始取区') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    panel_request(panel, 1, 0, 'opening', id: '1-1', opening: 'down')
    T.assert_equal(nil, panel_request(panel, 2, 1, 'repick'))
    panel.send(:cancel_pick)
    result = panel_request(panel, 3, 1, 'select', ids: ['1-1'])
    T.assert_equal('down', result['state']['layout']['doors'].first['opening'])
    T.assert(!panel.send(:replace_region, T.region(4.0, 600.0), nil)['ok'])
    T.assert_equal(T.region, panel.send(:snapshot, 3)['state']['region'])
    T.assert(panel.send(:replace_region, T.region(1200.0, 720.0), nil)['ok'])
    T.assert_equal(1200.0, panel.send(:snapshot, 3)['state']['region']['width_mm'])
  ensure
    panel.close
  end
end

T.test('预选一个矩形面直接取区，保留选择，正面朝观察者') do
  T.with_temp_model do |model|
    face = model.entities.add_face(T.rect_points(0, 0, 900, 720))
    model.selection.clear
    model.selection.add(face)
    region = SuDoor::Main.preselected_region(model)
    T.assert_equal('face', region['mode'])
    T.assert_equal([[face.persistent_id]], region['reference_ids'])
    T.assert(Geom::Vector3d.new(region['n']).dot(model.active_view.camera.direction) <= 0)
    T.assert_equal([face], model.selection.to_a)
    model.selection.add(face.edges.first)
    T.assert_equal(nil, SuDoor::Main.preselected_region(model))
  end
end

T.test('四种内置配置仅显式应用，自定义配置不得覆盖内置名称') do
  store = SuDoorMemoryStore.new
  panel = SuDoor::DialogController::Panel.new(T.region, store: store)
  begin
    T.assert_equal(%w[外框生成 内空全盖 内空半盖 内嵌门板], panel.send(:snapshot, 0)['presets'])
    pending = panel_request(panel, 1, 0, 'load_config', name: '内空半盖', preset: true)
    T.assert_equal('confirm_basis', pending['error']['code'])
    accepted = panel_request(panel, 2, 0, 'accept')
    T.assert_equal(7.0, accepted['state']['layout']['bounds']['cover']['left'])
    T.assert(panel_request(panel, 3, 1, 'save_config', name: '内空全盖')['error'])
    T.assert(panel_request(panel, 4, 1, 'delete_config', name: '内空半盖', preset: true)['error'])
    T.assert_equal([], SuDoor::ConfigStore.config_names(store: store))
  ensure
    panel.close
  end
end

T.test('共用门间缝的两种确认路径都能执行或取消') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    panel_request(panel, 1, 0, 'set', field: 'gap_split', value: true)
    panel_request(panel, 2, 1, 'set', field: 'vertical_gap', value: 4.25)
    request = panel_request(panel, 3, 2, 'set', field: 'gap_split', value: false)
    T.assert_equal('confirm_join', request['error']['code'])
    T.assert_equal(true, panel_request(panel, 4, 2, 'dismiss')['state']['params']['gap_split'])
    panel_request(panel, 5, 2, 'set', field: 'gap_split', value: false)
    accepted = panel_request(panel, 6, 2, 'accept', keep: 'vertical_gap')
    T.assert_equal([false, 4.25, 4.25], accepted['state']['params'].values_at('gap_split', 'horizontal_gap', 'vertical_gap'))
  ensure
    panel.close
  end
end

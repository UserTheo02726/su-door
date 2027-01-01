# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/host/dialog'

def panel_request(panel, seq, revision, type, **args)
  intent = args.transform_keys(&:to_s).merge('type' => type)
  panel.request('seq' => seq, 'revision' => revision, 'intent' => intent)
end

T.test('空面板禁止生成，首拾可切换和取消，首次完成从有效矩形开始历史') do
  panel = SuDoor::DialogController::Panel.new(nil, store: SuDoorMemoryStore.new)
  model = Sketchup.active_model
  begin
    initial = panel.send(:snapshot, 0)
    T.assert_equal([nil, nil, 0], initial['state'].values_at('region', 'layout', 'revision'))
    T.assert_equal([2, 1], initial['state']['params'].values_at('cols', 'rows'))
    T.assert_equal('invalid', panel_request(panel, 1, 0, 'generate', count: 2)['error']['code'])
    panel_request(panel, 2, 0, 'repick', method: 'face')
    tool = model.tools.active_tool
    T.assert_equal(:face, tool.instance_variable_get(:@mode))
    panel.send(:switch_pick, '{"seq":2,"method":"diag"}')
    T.assert_equal(:two_points, tool.instance_variable_get(:@mode))
    panel.send(:cancel_pick)
    T.assert_equal(nil, panel.send(:snapshot, 2)['state']['region'])
    panel_request(panel, 3, 0, 'repick', method: '3pt')
    panel.send(:switch_pick, '{"seq":2,"method":"face"}')
    tool = model.tools.active_tool
    T.assert_equal(:three_points, tool.instance_variable_get(:@mode))
    tool.instance_variable_get(:@on_complete).call(T.region)
    state = panel.send(:snapshot, 3)['state']
    T.assert_equal(T.region, state['region'])
    T.assert_equal(2, state['layout']['count'])
    T.assert_equal(false, state['can_undo'])
    T.assert_equal(1, panel_request(panel, 4, 0, 'set', field: 'offset', value: 1)['state']['revision'])
  ensure
    panel.close
    model.select_tool(nil) if model.tools.active_tool.equal?(tool)
  end
end

T.test('编辑、撤销重做、显式保存与取消均不写模型，新命令不继承上次参数') do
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
    panel_request(panel, 2, 1, 'undo')
    panel_request(panel, 3, 2, 'redo')
    panel_request(panel, 4, 3, 'save_config', name: '测试')
    saved = SuDoor::ConfigStore.load_config('测试', store: store)
    T.assert_equal(2.0, saved['offset'])
    T.assert_equal(SuDoor::Params::CONFIG_KEYS.sort, saved.keys.sort)
    panel_request(panel, 5, 3, 'set', field: 'offset', value: 7)
    T.assert_equal(2.0, SuDoor::ConfigStore.load_config('测试', store: store)['offset'])
  ensure
    panel.close
  end
  T.assert_equal(nil, panel_request(panel, 6, 4, 'generate', count: 2))
  T.assert_equal(before, [model.entities.size, model.materials.size, model.layers.size])
  T.assert_equal('{"cols":9,"door_thickness":88}', store.read('su-door', 'last_params', nil))
end

T.test('拒绝重复、旧版本请求和未纠正的错误输入，保留有效布局') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    result = panel_request(panel, 1, 0, 'set', field: 'cols', value: 3)
    T.assert_equal(1, result['state']['revision'])
    T.assert_equal(nil, panel_request(panel, 1, 1, 'undo'))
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

T.test('丢失手动宽度的确认无法绕过，可取消后重试，接受只记一步') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    panel_request(panel, 1, 0, 'set', field: 'widths', value: [446.5, 447.5])
    result = panel_request(panel, 2, 1, 'set', field: 'cols', value: 3, confirmed: true)
    T.assert_equal('confirm_grid', result['error']['code'])
    T.assert_equal('pending', panel_request(panel, 3, 1, 'generate', count: 2)['error']['code'])
    T.assert_equal(2, panel_request(panel, 4, 1, 'dismiss')['state']['layout']['count'])
    panel_request(panel, 5, 1, 'set', field: 'cols', value: 3)
    T.assert_equal(3, panel_request(panel, 6, 1, 'accept')['state']['layout']['count'])
    T.assert_equal([446.5, 447.5], panel_request(panel, 7, 2, 'undo')['state']['layout']['widths'])
  ensure
    panel.close
  end
end

T.test('重新拾取取消后面板仍可编辑，失败不切换原始取区') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    panel_request(panel, 1, 0, 'opening', id: '1-1', opening: 'down')
    { 'face' => :face, 'diag' => :two_points, '3pt' => :three_points }.each_with_index do |(method, mode), i|
      T.assert_equal(nil, panel_request(panel, 2 + i, 1, 'repick', method: method))
      T.assert_equal(mode, Sketchup.active_model.tools.active_tool.instance_variable_get(:@mode))
      panel.send(:cancel_pick)
    end
    T.assert_equal('choice', panel_request(panel, 5, 1, 'repick', method: 'unknown')['error']['code'])
    result = panel_request(panel, 6, 1, 'select', ids: ['1-1'])
    T.assert_equal('down', result['state']['layout']['doors'].first['opening'])
    T.assert(!panel.send(:replace_region, T.region(4.0, 600.0))['ok'])
    T.assert_equal(T.region, panel.send(:snapshot, 6)['state']['region'])
    T.assert(panel.send(:replace_region, T.region(1200.0, 720.0))['ok'])
    T.assert_equal(1200.0, panel.send(:snapshot, 6)['state']['region']['width_mm'])
    T.assert_equal(T.region, panel_request(panel, 7, 2, 'undo')['state']['region'])
    T.assert_equal(1200.0, panel_request(panel, 8, 3, 'redo')['state']['region']['width_mm'])
  ensure
    panel.close
  end
end

T.test('重拾后撤销恢复原引用的失效状态，生成被拦截后可重做并保留草稿') do
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    panel_request(panel, 1, 0, 'set', field: 'offset', value: -18)
    panel.send(:reference).onTransactionCommit(Sketchup.active_model)
    T.assert(panel.send(:replace_region, T.region(1200.0, 720.0))['ok'])
    undone = panel_request(panel, 2, 2, 'undo')
    T.assert_equal('reference', undone['reference_error']['code'])
    blocked = panel_request(panel, 3, 3, 'generate', count: 2)
    T.assert_equal('reference', blocked['error']['code'])
    T.assert_equal(undone['state'], blocked['state'])
    restored = panel_request(panel, 4, 3, 'redo')
    T.assert_equal(nil, restored['reference_error'])
    T.assert_equal(-18, restored['state']['params']['offset'])
  ensure
    panel.close
  end
end

T.test('三种内置配置仅显式应用，自定义配置不得覆盖内置名称') do
  store = SuDoorMemoryStore.new
  panel = SuDoor::DialogController::Panel.new(T.region, store: store)
  begin
    T.assert_equal(['全盖 18mm', '半盖 9mm', '内嵌门板'], panel.send(:snapshot, 0)['presets'])
    accepted = panel_request(panel, 1, 0, 'load_config', name: '半盖 9mm', preset: true)
    T.assert_equal(7.0, accepted['state']['layout']['bounds']['cover']['left'])
    T.assert(panel_request(panel, 3, 1, 'save_config', name: '全盖 18mm')['error'])
    T.assert(panel_request(panel, 4, 1, 'delete_config', name: '半盖 9mm', preset: true)['error'])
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

T.test('协议回包支持优化门宽、撤销重做、锁定及均分，不接受过期生成') do
  panel = SuDoor::DialogController::Panel.new(T.region(900.5), store: SuDoorMemoryStore.new)
  begin
    applied = panel_request(panel, 1, 0, 'set', widths: [447, 447.5])
    T.assert_equal([true, false, 1], applied['state'].values_at('can_undo', 'can_redo', 'revision'))
    undone = panel_request(panel, 2, 1, 'undo')
    T.assert_equal([false, true, 2], undone['state'].values_at('can_undo', 'can_redo', 'revision'))
    T.assert_equal('stale', panel_request(panel, 3, 0, 'generate', count: 2)['error']['code'])
    T.assert_equal(applied['state']['layout'], panel_request(panel, 4, 2, 'redo')['state']['layout'])
    locked = panel_request(panel, 5, 3, 'lock', axis: 'col', index: 0)
    T.assert_equal([true, false], locked['state']['layout']['locks']['col'])
    panel_request(panel, 6, 4, 'lock', axis: 'col', index: 0)
    T.assert_equal([447.25, 447.25], panel_request(panel, 7, 5, 'equalize')['state']['layout']['widths'])
  ensure
    panel.close
  end
end

T.test('生成成功后保留面板与参数，清空参考和历史并自动进入下一次取区') do
  model = Sketchup.active_model
  panel = SuDoor::DialogController::Panel.new(T.region(1200.0, 900.0), store: SuDoorMemoryStore.new)
  singleton = SuDoor::Builder.singleton_class
  singleton.alias_method :__test_original_build, :build
  singleton.define_method(:build) { |_session, _reference| { 'count' => 3, 'batch_id' => 'test' } }
  begin
    seq = 0
    revision = 0
    [
      ['set', { field: 'cols', value: 3 }],
      ['set', { field: 'offset', value: -18 }],
      ['lock', { axis: 'col', index: 0 }],
      ['select', { ids: ['1-1'] }]
    ].each do |type, args|
      seq += 1
      response = panel_request(panel, seq, revision, type, **args)
      revision = response['state']['revision']
    end
    params = JSON.parse(JSON.generate(panel.send(:snapshot, seq)['state']['params']))
    seq += 1
    response = panel_request(panel, seq, revision, 'generate', count: 3)
    T.assert(response, '生成成功后应返回状态而不是关闭面板')
    state = response['state']
    T.assert_equal(false, panel.instance_variable_get(:@closed))
    T.assert_equal([nil, nil], state.values_at('region', 'layout'))
    T.assert_equal(params, state['params'])
    T.assert_equal([], state['selection'])
    T.assert_equal([false, false], state.values_at('can_undo', 'can_redo'))
    T.assert(response['notice'].include?('已生成 3 扇'))
    T.assert_equal('diag', response['waiting_pick'])
    T.assert(panel.instance_variable_get(:@references).empty?)
    T.assert(panel.instance_variable_get(:@waiting_pick))
    tool = model.tools.active_tool
    T.assert(tool.is_a?(SuDoor::PickTool), '应自动重新激活视口取区工具')

    new_region = T.region(1300.0, 950.0)
    tool.instance_variable_get(:@on_complete).call(new_region)
    picked = panel.send(:snapshot, seq)['state']
    T.assert_equal(new_region, picked['region'])
    T.assert_equal(params, picked['params'])
    T.assert(picked['layout']['locks'].values.all? { |locks| locks.none? })
    T.assert_equal([false, false], picked.values_at('can_undo', 'can_redo'))
    model.select_tool(nil) if model.tools.active_tool.equal?(tool)
  ensure
    singleton.alias_method :build, :__test_original_build
    singleton.remove_method :__test_original_build
    panel.close
  end
end

T.test('生成后取消或关闭窗口仍清理取区工具并关闭面板') do
  model = Sketchup.active_model
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  singleton = SuDoor::Builder.singleton_class
  singleton.alias_method :__test_original_build, :build
  singleton.define_method(:build) { |_session, _reference| { 'count' => 2, 'batch_id' => 'test' } }
  begin
    response = panel_request(panel, 1, 0, 'generate', count: 2)
    T.assert(response)
    tool = model.tools.active_tool
    T.assert(tool.is_a?(SuDoor::PickTool))
    panel.close
    T.assert(panel.instance_variable_get(:@closed))
    T.assert(panel.instance_variable_get(:@references).empty?)
    T.assert(!model.tools.active_tool.equal?(tool))
  ensure
    singleton.alias_method :build, :__test_original_build
    singleton.remove_method :__test_original_build
    panel.close unless panel.instance_variable_get(:@closed)
  end
end

T.test('取消草稿清空拾取面、锁、选区和历史并保留参数，不关闭面板') do
  model = Sketchup.active_model
  panel = SuDoor::DialogController::Panel.new(T.region(1200.0, 900.0), store: SuDoorMemoryStore.new)
  begin
    revision = 0
    [['set', { field: 'cols', value: 3 }], ['set', { field: 'offset', value: -18 }],
     ['lock', { axis: 'col', index: 0 }], ['select', { ids: ['1-1'] }]].each_with_index do |(type, args), i|
      response = panel_request(panel, i + 1, revision, type, **args)
      revision = response['state']['revision']
    end
    params = JSON.parse(JSON.generate(panel.send(:snapshot, 4)['state']['params']))
    T.assert_equal(nil, panel_request(panel, 5, revision, 'repick', method: 'diag'))
    T.assert_equal(true, panel.send(:snapshot, 5)['picking_active'])
    T.assert_equal('diag', panel.send(:snapshot, 5)['pick_tool'])
    response = panel_request(panel, 6, revision, 'cancel')
    T.assert(response, '取消草稿应返回状态')
    T.assert_equal(false, panel.instance_variable_get(:@closed))
    T.assert_equal(false, response['picking_active'])
    T.assert_equal('diag', response['pick_tool'])
    state = response['state']
    T.assert_equal([nil, nil], state.values_at('region', 'layout'))
    T.assert_equal(params, state['params'])
    T.assert_equal([], state['selection'])
    T.assert_equal([false, false], state.values_at('can_undo', 'can_redo'))
    T.assert(panel.instance_variable_get(:@references).empty?)
    T.assert(!model.tools.active_tool.is_a?(SuDoor::PickTool))

    panel.close
    T.assert(panel.instance_variable_get(:@closed))
    T.assert(panel.instance_variable_get(:@references).empty?)
  ensure
    panel.close unless panel.instance_variable_get(:@closed)
    model.select_tool(nil)
  end
end

T.test('外部切换工具触发 PickTool#deactivate 时 picking_active 归零且不反向切工具') do
  model = Sketchup.active_model
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  other = Object.new
  other.define_singleton_method(:activate) {}
  other.define_singleton_method(:deactivate) { |_view| }
  begin
    T.assert_equal(nil, panel_request(panel, 1, 0, 'repick', method: 'face'))
    tool = model.tools.active_tool
    T.assert(tool.is_a?(SuDoor::PickTool))
    T.assert_equal(true, panel.send(:snapshot, 1)['picking_active'])
    T.assert_equal('face', panel.send(:snapshot, 1)['pick_tool'])
    model.select_tool(other)
    T.assert(model.tools.active_tool.equal?(other), 'deactivate 不得反向调用 select_tool')
    T.assert_equal(false, panel.send(:snapshot, 1)['picking_active'])
    T.assert_equal(nil, panel.instance_variable_get(:@picker))
  ensure
    panel.close unless panel.instance_variable_get(:@closed)
    model.select_tool(nil)
  end
end

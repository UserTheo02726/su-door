# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/core/session'

T.test('JSON 往返不损失小数，新会话使用干净默认值') do
  session = SuDoor::Session.new(T.region(710.85, 275.87))
  T.set(session, 'basis', 'opening')
  T.set(session, 'cols', 4)
  T.set(session, 'door_thickness', '18.1234')
  snapshot = JSON.parse(JSON.generate(session.state))
  T.assert_equal(session.state, snapshot)
  T.assert_in_delta(184.2125, snapshot['layout']['widths'][0], 1e-10)
  T.assert_equal(18.1234, snapshot['params']['door_thickness'])
  T.assert_equal(SuDoor::Params.defaults, SuDoor::Session.new(T.region).state['params'])
end

T.test('配置白名单只包含安装与缝，应用保留格数、留空、开向及翻转') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'rows', 2)
  T.set(session, 'blank_top', 100)
  session.apply('type' => 'opening', 'id' => '1-1', 'opening' => 'up')
  session.apply('type' => 'flip')
  saved = SuDoor::Params.config(session.state['params'])
  T.assert_equal(%w[basis mount door_thickness offset extension gap vertical_gap horizontal_gap
                   extension_linked gap_linked gap_split], saved.keys)
  saved['gap']['top'] = 7.25
  T.assert_equal(2.0, session.state['params']['gap']['top'])
  T.assert(session.apply('type' => 'apply_config', 'config' => saved)['ok'])
  T.assert_equal([2, 100.0], session.state['params'].values_at('rows', 'blank_top'))
  T.assert_equal('up', session.state['layout']['doors'].first['opening'])
  T.assert(session.state['region']['flipped'])
  T.set(session, 'gap.top', 4)
  T.assert_equal(7.25, saved['gap']['top'])
end

T.test('旧内嵌配置显式核对基准，迁移门面位置和内部缝，忽略旧板件参数') do
  old = { 'mount' => 'inset', 'inset_depth' => 21.0, 'door_thickness' => 18.0,
          'cols' => 7, 'blank_top' => 200, 'divider_depth' => 700, 'edge_band_door' => {},
          'gap' => { 'left' => 1.0, 'right' => 4.0, 'top' => 4.0, 'bottom' => 3.0 } }
  session = SuDoor::Session.new(T.region)
  before = session.state
  intent = { 'type' => 'apply_config', 'config' => old }
  T.assert_equal('confirm_basis', session.apply(intent)['error']['code'])
  T.assert(before.equal?(session.state))
  T.assert(session.apply(intent.merge('confirmed' => true))['ok'])
  params = session.state['params']
  T.assert_equal(['opening', -3.0, 2.5, 3.5, 2, 0.0],
                 params.values_at('basis', 'offset', 'vertical_gap', 'horizontal_gap', 'cols', 'blank_top'))
  T.assert_equal(SuDoor::Params.defaults.keys.sort, params.keys.sort)
  T.assert_equal(7, old['cols'])
end

T.test('配置试算失败整套丢弃') do
  session = SuDoor::Session.new(T.region)
  before = session.state
  config = SuDoor::Params.config(before['params']).merge('offset' => 5, 'vertical_gap' => 920)
  result = session.apply('type' => 'apply_config', 'config' => config)
  T.assert_equal(24.0, result['error']['delta_mm'])
  T.assert(before.equal?(session.state))
end

T.test('行列重排保护人工结果，确认后才能生效') do
  session = SuDoor::Session.new(T.region)
  session.apply('type' => 'opening', 'id' => '1-2', 'opening' => 'down')
  before = session.state
  T.assert_equal('confirm_grid', T.set(session, 'cols', 4)['error']['code'])
  T.assert(before.equal?(session.state))
  session.apply('type' => 'set', 'field' => 'cols', 'value' => 4, 'confirmed' => true)
  T.assert_equal(4, session.state['layout']['count'])
end

T.test('生成复核拒绝数量变化、门缝重叠或开向损坏') do
  session = SuDoor::Session.new(T.region)
  T.assert_raises(SuDoor::Rejected) { session.check_generation!(1) }
  session.check_generation!(2)
  door = session.state['layout']['doors'].last
  door['x'] -= 10
  T.assert_raises(SuDoor::Rejected) { session.check_generation!(2) }
  door['x'] += 10
  door['opening'] = 'broken'
  T.assert_raises(SuDoor::Rejected) { session.check_generation!(2) }
end

T.test('双罗盘分别联动，重勾保留边差，主动提交后才联动') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'extension_linked', false)
  T.set(session, 'extension.left', 9)
  T.set(session, 'gap.right', 1.5)
  T.set(session, 'extension_linked', true)
  params = session.state['params']
  T.assert_equal(9.0, params['extension']['left'])
  T.assert_equal(0.0, params['extension']['right'])
  T.assert_equal(SuDoor::Params.sides(1.5), params['gap'])
  T.assert_equal([2.0, 2.0], params.values_at('vertical_gap', 'horizontal_gap'))
  T.set(session, 'extension.left', 9)
  T.assert_equal(SuDoor::Params.sides(9.0), session.state['params']['extension'])
  T.assert_equal(SuDoor::Params.sides(7.5), session.state['layout']['bounds']['cover'])
end

T.test('联动跨轴冲突整体回退，保留原始读数') do
  session = SuDoor::Session.new(T.region)
  before = session.state
  result = T.set(session, 'gap.left', 380)
  T.assert_equal(['row', 40.0], result['error'].values_at('target', 'delta_mm'))
  T.assert(before.equal?(session.state))
end

T.test('基准切回恢复延伸和联动状态，内嵌仅暂时禁用') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'extension_linked', false)
  T.set(session, 'extension.top', 3)
  T.set(session, 'basis', 'opening')
  T.assert(session.state['params']['extension_linked'])
  T.assert_equal(SuDoor::Params.sides(16.0), session.state['layout']['bounds']['cover'])
  T.set(session, 'mount', 'inset')
  T.assert_equal(SuDoor::Params.sides(-2.0), session.state['layout']['bounds']['cover'])
  T.set(session, 'mount', 'overlay')
  T.set(session, 'basis', 'outer')
  T.assert(!session.state['params']['extension_linked'])
  T.assert_equal(3.0, session.state['params']['extension']['top'])
end

T.test('分设继承共用值，恢复共用时必须明确选一轴，仅扣一次') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'rows', 2)
  T.set(session, 'inner_gap', 3.25)
  T.set(session, 'gap_split', true)
  T.assert_equal([3.25, 3.25], session.state['params'].values_at('vertical_gap', 'horizontal_gap'))
  T.set(session, 'horizontal_gap', 4)
  before = session.state
  T.assert_equal('confirm_join', T.set(session, 'gap_split', false)['error']['code'])
  T.assert(before.equal?(session.state))
  session.apply('type' => 'set', 'field' => 'gap_split', 'value' => false, 'keep' => 'horizontal_gap')
  T.assert_equal([446.0, 446.0], session.state['layout']['widths'])
  T.assert_equal([356.0, 356.0], session.state['layout']['heights'])
  T.assert(!session.state['params']['gap_split'])
end

T.test('旧配置按原边差和门缝还原独立状态，保存后再次载入保持一致') do
  config = SuDoor::Params.config(SuDoor::Params.defaults).except(*SuDoor::Params::LINKS)
  config['gap']['left'] = 1
  config['vertical_gap'] = 5.5
  loaded = SuDoor::Params.read_config(config)
  T.assert_equal([false, true, true], loaded.values_at('gap_linked', 'extension_linked', 'gap_split'))
  T.assert_equal(loaded, SuDoor::Params.read_config(loaded))
end

T.test('选区不改布局，反向选择后按正面左右设为对开，支持不等宽') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'cols', 3)
  session.apply('type' => 'resize', 'axis' => 'col', 'index' => 1, 'value' => 240)
  before = session.state['layout']
  session.apply('type' => 'select', 'ids' => ['1-3'])
  session.apply('type' => 'select', 'ids' => ['1-2'], 'toggle' => true)
  T.assert(session.state['can_pair'])
  T.assert(before.equal?(session.state['layout']))
  T.assert(session.apply('type' => 'pair')['ok'])
  layout = session.state['layout']
  T.assert_equal(%w[left left right], layout['doors'].map { |door| door['opening'] })
  T.assert_equal(3, layout['count'])
  T.assert_equal(before['widths'], layout['widths'])
  session.apply('type' => 'batch_opening', 'opening' => 'up')
  T.assert_equal(%w[left up up], session.state['layout']['doors'].map { |door| door['opening'] })
  revision = session.state['revision']
  session.apply('type' => 'batch_opening', 'opening' => 'up')
  T.assert_equal(revision, session.state['revision'])
end

T.test('隔列、跨行及三扇选区拒绝对开，不补选不改向') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'cols', 3)
  T.set(session, 'rows', 2)
  [%w[1-1 1-3], %w[1-1 2-2], %w[1-1 1-2 1-3]].each do |ids|
    session.apply('type' => 'select', 'ids' => ids)
    before = session.state
    T.assert(!before['can_pair'])
    T.assert_equal('pair', session.apply('type' => 'pair')['error']['code'])
    T.assert(before.equal?(session.state))
  end
end

T.test('四向标记有限且交点位于铰链侧中点') do
  expected = {
    'left' => [[447, 716], [0, 358], [447, 0]],
    'right' => [[0, 716], [447, 358], [0, 0]],
    'up' => [[0, 0], [223.5, 716], [447, 0]],
    'down' => [[0, 716], [223.5, 0], [447, 716]]
  }
  session = SuDoor::Session.new(T.region)
  expected.each do |direction, points|
    session.apply('type' => 'opening', 'id' => '1-1', 'opening' => direction)
    T.assert_equal(points, session.state['layout']['doors'].first['mark'])
  end
end

T.test('重取区保留定尺比例和开向，同尺寸只改位置，失败保留旧取区') do
  session = SuDoor::Session.new(T.region)
  session.apply('type' => 'resize', 'axis' => 'col', 'index' => 0, 'value' => 300)
  session.apply('type' => 'opening', 'id' => '1-1', 'opening' => 'down')
  before = session.state
  T.assert(!session.apply('type' => 'repick', 'region' => T.region(4, 600))['ok'])
  T.assert(before.equal?(session.state))
  moved = T.region.merge('origin_mm' => [45.0, 0, 0])
  T.assert(session.apply('type' => 'repick', 'region' => moved)['ok'])
  T.assert_equal(before['layout'], session.state['layout'])
  T.assert(session.apply('type' => 'repick', 'region' => T.region(1794.0, 720.0))['ok'])
  T.assert_equal([600.0, 1188.0], session.state['layout']['widths'])
  T.assert_equal('down', session.state['layout']['doors'].first['opening'])
end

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
  T.assert_equal(%w[basis mount door_thickness offset extension gap vertical_gap horizontal_gap], saved.keys)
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

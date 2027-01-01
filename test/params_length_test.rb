# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/core/session'

T.test('三扇中间改宽只移动右缝，末列改宽移动左缝') do
  session = SuDoor::Session.new(T.region(908.0))
  T.set(session, 'cols', 3)
  intent = { 'type' => 'resize', 'axis' => 'col', 'index' => 1, 'value' => '320' }
  T.assert(session.apply(intent)['ok'])
  T.assert_equal([300.0, 320.0, 280.0], session.state['layout']['widths'])
  T.assert(session.apply(intent.merge('index' => 2, 'value' => 310))['ok'])
  T.assert_equal([300.0, 290.0, 310.0], session.state['layout']['widths'])
end

T.test('按成品净高定尺，其他轴保持原值') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'rows', 2)
  session.apply('type' => 'resize', 'axis' => 'row', 'index' => 0, 'value' => 300)
  T.assert_equal([300.0, 414.0], session.state['layout']['heights'])
  T.assert_equal([447.0, 447.0], session.state['layout']['widths'])
  T.assert_equal(418.0, session.state['layout']['doors'][0]['y'])
end

T.test('外包变化按人工净宽比例分配，不按显示值重算') do
  session = SuDoor::Session.new(T.region)
  session.apply('type' => 'resize', 'axis' => 'col', 'index' => 0, 'value' => 300.12345678)
  T.set(session, 'gap_linked', false)
  T.set(session, 'gap.right', 1.0)
  T.assert_in_delta(300.12345678 * 895.0 / 894.0, session.state['layout']['widths'][0], 1e-10)
end

T.test('冲突指出编辑列和差额，拒绝越界、无效索引及单行定尺') do
  session = SuDoor::Session.new(T.region)
  before = session.state
  intent = { 'type' => 'resize', 'axis' => 'col', 'index' => 0, 'value' => 944.0 }
  error = session.apply(intent)['error']
  T.assert_equal(['col', 0, 50.0], error.values_at('target', 'index', 'delta_mm'))
  [{ 'index' => -1 }, { 'index' => 2 }, { 'axis' => 'row' }, { 'value' => 'NaN' },
   { 'value' => -50 }, { 'value' => 0 }].each do |change|
    T.assert(!session.apply(intent.merge(change))['ok'])
    T.assert(before.equal?(session.state))
  end
end

T.test('一扇门无内缝，改门间缝不改净宽') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'cols', 1)
  T.set(session, 'vertical_gap', 1000)
  T.assert_equal([896.0], session.state['layout']['widths'])
end

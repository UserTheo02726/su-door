# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/core/session'

T.test('默认外框起排，两扇左开右开') do
  session = SuDoor::Session.new(T.region)
  layout = session.state['layout']
  T.assert_equal([447.0, 447.0], layout['widths'])
  T.assert_equal([716.0], layout['heights'])
  T.assert_equal(%w[left right], layout['doors'].map { |d| d['opening'] })
  T.assert_equal([2.0, 451.0], layout['doors'].map { |d| d['x'] })
  T.assert_equal([0.0, 18.0], layout['bounds'].values_at('z0', 'z1'))
  T.assert_equal([896.0, 716.0], layout['bounds'].values_at('w', 'h'))
end

[
  [864.0, 684.0, 2, 1, 'overlay', 447.0, 716.0],
  [764.0, 1084.0, 3, 2, 'overlay', 264.0, 557.0],
  [764.0, 1084.0, 3, 2, 'inset', 252.0, 539.0],
  [710.85, 275.87, 4, 1, 'overlay', 184.2125, 307.87]
].each do |width, height, cols, rows, mount, w, h|
  T.test("内空 #{width}×#{height} #{mount} 每扇 #{w}×#{h}") do
    session = SuDoor::Session.new(T.region(width, height))
    { 'basis' => 'opening', 'mount' => mount, 'cols' => cols, 'rows' => rows }.each do |field, value|
      T.assert(T.set(session, field, value)['ok'])
    end
    layout = session.state['layout']
    T.assert_equal(cols * rows, layout['count'])
    layout['doors'].each do |door|
      T.assert_in_delta(w, door['w'], 1e-10)
      T.assert_in_delta(h, door['h'], 1e-10)
    end
    T.assert_equal(mount == 'overlay' ? 16.0 : -2.0, layout['bounds']['cover']['left'])
  end
end

T.test('上下留空先扣，四边延伸允许负值，横竖缝独立扣减') do
  params = SuDoor::Params.defaults.merge(
    'blank_top' => 200.0, 'blank_bottom' => 30.0, 'rows' => 2,
    'extension' => { 'left' => -2.0, 'right' => 10.0, 'top' => 18.0, 'bottom' => 0.0 },
    'gap' => { 'left' => 1.0, 'right' => 4.0, 'top' => 2.0, 'bottom' => 3.0 },
    'vertical_gap' => 3.5, 'horizontal_gap' => 0.0
  )
  result = SuDoor::Layout.compute(T.region, params)
  first, second, third = result['doors']
  T.assert_equal(3.0, first['x'])
  T.assert_equal(536.0, first['y'] + first['h'])
  T.assert_equal(33.0, third['y'])
  T.assert_equal(3.5, second['x'] - first['x'] - first['w'])
  T.assert_equal(first['y'], third['y'] + third['h'])
  T.assert_equal(906.0, second['x'] + second['w'])
end

T.test('改变门厚和进退量按安装方式定位，保留平面尺寸') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'offset', 2)
  T.assert_equal([2.0, 20.0], session.state['layout']['bounds'].values_at('z0', 'z1'))
  T.set(session, 'basis', 'opening')
  T.set(session, 'mount', 'inset')
  T.set(session, 'offset', -3)
  T.assert_equal([-21.0, -3.0], session.state['layout']['bounds'].values_at('z0', 'z1'))
  T.set(session, 'door_thickness', 25)
  T.assert_equal([-28.0, -3.0], session.state['layout']['bounds'].values_at('z0', 'z1'))
  T.assert_equal([447.0, 447.0], session.state['layout']['widths'])
end

T.test('外框与内空分别记住本次延伸，内嵌临时忽略延伸') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'extension.left', 5)
  T.set(session, 'basis', 'opening')
  T.set(session, 'extension.left', 9)
  T.set(session, 'mount', 'inset')
  T.assert_equal(2.0, session.state['layout']['bounds']['x'])
  T.set(session, 'mount', 'overlay')
  T.assert_equal(-7.0, session.state['layout']['bounds']['x'])
  T.set(session, 'basis', 'outer')
  T.assert_equal(-3.0, session.state['layout']['bounds']['x'])
  T.assert_equal(900.0, session.state['region']['width_mm'])
end

T.test('万格上限按总格数检查') do
  session = SuDoor::Session.new(T.region)
  T.set(session, 'rows', 100)
  T.assert(T.set(session, 'cols', 100)['ok'])
  T.assert_equal(10_000, session.state['layout']['count'])
  T.assert_equal('limit', T.set(session, 'cols', 101)['error']['code'])
end

[
  ['cols', 1.5], ['rows', 0], ['gap.top', -1], ['vertical_gap', -2], ['door_thickness', 0],
  ['horizontal_gap', -1], ['offset', '1e999'], ['offset', ''], ['extension.left', 'abc'],
  ['blank_top', 720], ['blank_bottom', -1], ['mount', 'inset'], ['basis', 'unknown']
].each do |field, value|
  T.test("拒绝 #{field}=#{value.inspect} 时原快照不变") do
    session = SuDoor::Session.new(T.region)
    before = session.state
    result = T.set(session, field, value)
    T.assert(!result['ok'])
    T.assert(before.equal?(session.state))
  end
end

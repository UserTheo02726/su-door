# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/core/session'

T.test('默认单面起排，两扇左开右开') do
  session = SuDoor::Session.new(T.region)
  layout = session.state['layout']
  T.assert_equal([], session.state['params'].keys & %w[basis mount])
  T.assert_equal([447.0, 447.0], layout['widths'])
  T.assert_equal([716.0], layout['heights'])
  T.assert_equal(%w[left right], layout['doors'].map { |d| d['opening'] })
  T.assert_equal([2.0, 451.0], layout['doors'].map { |d| d['x'] })
  T.assert_equal([0.0, 18.0], layout['bounds'].values_at('z0', 'z1'))
  T.assert_equal([896.0, 716.0], layout['bounds'].values_at('w', 'h'))
end

[
  [864.0, 684.0, 2, 1, 18, 447.0, 716.0],
  [764.0, 1084.0, 3, 2, 18, 264.0, 557.0],
  [764.0, 1084.0, 3, 2, 0, 252.0, 539.0],
  [710.85, 275.87, 4, 1, 18, 184.2125, 307.87]
].each do |width, height, cols, rows, extension, w, h|
  T.test("拾取 #{width}×#{height} 延伸 #{extension} 每扇 #{w}×#{h}") do
    session = SuDoor::Session.new(T.region(width, height))
    { 'extension.left' => extension, 'cols' => cols, 'rows' => rows }.each do |field, value|
      T.assert(T.set(session, field, value)['ok'])
    end
    layout = session.state['layout']
    T.assert_equal(cols * rows, layout['count'])
    layout['doors'].each do |door|
      T.assert_in_delta(w, door['w'], 1e-10)
      T.assert_in_delta(h, door['h'], 1e-10)
    end
    T.assert_equal(extension - 2.0, layout['bounds']['cover']['left'])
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

T.test('进退量只定位门背，厚度独立决定门正面') do
  session = SuDoor::Session.new(T.region)
  T.assert(T.set(session, 'offset', '-3 × (2 + 4)')['ok'])
  T.assert_equal([-18.0, 0.0], session.state['layout']['bounds'].values_at('z0', 'z1'))
  T.assert(T.set(session, 'door_thickness', '2.5 * 10')['ok'])
  T.assert_equal([-18.0, 7.0], session.state['layout']['bounds'].values_at('z0', 'z1'))
  T.assert_equal([447.0, 447.0], session.state['layout']['widths'])
end

T.test('负留空扩展拾取面，四边相对量只取延伸减边缝') do
  session = SuDoor::Session.new(T.region)
  T.assert(T.set(session, 'blank_top', '−（10.5 ＋ .5）× 2')['ok'])
  T.assert(T.set(session, 'blank_bottom', '-8 ÷ 2 + 1')['ok'])
  T.assert(T.set(session, 'extension.top', '-2')['ok'])
  box = session.state['layout']['bounds']
  T.assert_equal([4, 1, 892, 737], box.values_at('x', 'y', 'w', 'h'))
  T.assert_equal(SuDoor::Params.sides(-4), box['cover'])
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
  ['blank_top', 720], ['blank_bottom', 721], ['mount', 'inset'], ['basis', 'opening'],
  ['cols', '2 / 0'], ['offset', Float::NAN], ['blank_top', Float::INFINITY], ['extension.top', '1e308 * 2 / 2'],
  ['blank_top', '(1+2'], ['gap.top', '1..2'], ['offset', '2 3'], ['offset', '3 *'], ['offset', '()'],
  ['offset', '1 + Kernel.exit'], ['gap.left', 450], ['extension.left', -400]
].each do |field, value|
  T.test("拒绝 #{field}=#{value.inspect} 时原快照不变") do
    session = SuDoor::Session.new(T.region)
    before = session.state
    result = T.set(session, field, value)
    T.assert(!result['ok'])
    T.assert(before.equal?(session.state))
  end
end

module SuDoorLayoutTest
  def self.grid(cols = 2, rows = 2)
    session = SuDoor::Session.new(T.region(400.0, 400.0))
    { 'gap.left' => 0, 'inner_gap' => 0, 'cols' => cols, 'rows' => rows }.each do |field, value|
      T.assert(T.set(session, field, value)['ok'])
    end
    session
  end

  def self.edit(session, type, axis, index, value = true)
    result = session.apply('type' => type, 'axis' => axis, 'index' => index, 'value' => value)
    T.assert(result['ok'], result.inspect)
  end

  def self.reject(session, intent, code)
    before = session.state
    snapshot = JSON.generate(before)
    result = session.apply(intent)
    T.assert(!result['ok'])
    T.assert_equal(code, result['error']['code'])
    T.assert(before.equal?(session.state))
    T.assert_equal(snapshot, JSON.generate(session.state))
    result['error']
  end
end

T.test('400 无缝锁首列 200，2→5 均分剩余列，保留另一轴手动尺寸和锁') do
  session = SuDoorLayoutTest.grid
  SuDoorLayoutTest.edit(session, 'resize', 'row', 0, '100+2*25')
  SuDoorLayoutTest.edit(session, 'lock', 'row', 1)
  SuDoorLayoutTest.edit(session, 'lock', 'col', 0)
  T.assert(T.set(session, 'cols', '2+3')['ok'])
  layout = session.state['layout']
  T.assert_equal([200, 50, 50, 50, 50], layout['widths'])
  T.assert_equal([150, 250], layout['heights'])
  T.assert_equal([false, true], layout['locks']['row'])
  T.assert_equal([true, false, false, false, false], layout['locks']['col'])
end

T.test('底行 2→3→2 锚定尺寸与开向，列宽和锁不动') do
  session = SuDoorLayoutTest.grid
  SuDoorLayoutTest.edit(session, 'resize', 'row', 1, 120)
  SuDoorLayoutTest.edit(session, 'lock', 'row', 1)
  SuDoorLayoutTest.edit(session, 'resize', 'col', 0, 160)
  SuDoorLayoutTest.edit(session, 'lock', 'col', 0)
  T.assert(session.apply('type' => 'opening', 'id' => '2-1', 'opening' => 'up')['ok'])
  T.assert(T.set(session, 'rows', 3)['ok'])
  layout = session.state['layout']
  T.assert_equal([140, 140, 120], layout['heights'])
  T.assert_equal([false, false, true], layout['locks']['row'])
  T.assert_equal([160, 240], layout['widths'])
  T.assert_equal([true, false], layout['locks']['col'])
  T.assert_equal('up', layout['doors'][4]['opening'])
  T.assert_equal('left', layout['doors'][2]['opening'])
  T.assert(T.set(session, 'rows', 2)['ok'])
  T.assert_equal([280, 120], session.state['layout']['heights'])
  T.assert_equal('up', session.state['layout']['doors'][2]['opening'])
end

T.test('连续尾锁随新尾端平移，缩列遇前锁时拒绝丢锁') do
  session = SuDoorLayoutTest.grid(4, 1)
  [0, 2, 3].each { |index| SuDoorLayoutTest.edit(session, 'lock', 'col', index) }
  T.assert(T.set(session, 'cols', 5)['ok'])
  T.assert_equal([100, 50, 50, 100, 100], session.state['layout']['widths'])
  T.assert_equal([true, false, false, true, true], session.state['layout']['locks']['col'])
  SuDoorLayoutTest.reject(session, { 'type' => 'set', 'field' => 'cols', 'value' => 2 }, 'locked')
end

T.test('增加门间缝后锁宽超限，报告差额且整组回退') do
  session = SuDoorLayoutTest.grid
  SuDoorLayoutTest.edit(session, 'lock', 'col', 0)
  T.assert(T.set(session, 'vertical_gap', 60)['ok'])
  error = SuDoorLayoutTest.reject(session, { 'type' => 'set', 'field' => 'cols', 'value' => 5 }, 'space')
  T.assert_equal([0], error['locks'])
  T.assert_equal(40, error['delta_mm'])
end

{ 'col' => 'widths', 'row' => 'heights' }.each do |axis, key|
  T.test("#{axis} 先借还后一项，后项不足或锁定时向前借还，输入不加锁") do
    session = SuDoorLayoutTest.grid(4, 4)
    SuDoorLayoutTest.edit(session, 'resize', axis, 1, 120)
    T.assert_equal([100, 120, 80, 100], session.state['layout'][key])
    SuDoorLayoutTest.edit(session, 'resize', axis, 1, 200)
    T.assert_equal([20, 200, 80, 100], session.state['layout'][key])
    T.assert_equal([false] * 4, session.state['layout']['locks'][axis])
    SuDoorLayoutTest.edit(session, 'lock', axis, 2)
    SuDoorLayoutTest.edit(session, 'resize', axis, 1, 150)
    T.assert_equal([70, 150, 80, 100], session.state['layout'][key])
    SuDoorLayoutTest.edit(session, 'resize', axis, 1, 160)
    T.assert_equal([60, 160, 80, 100], session.state['layout'][key])
    intent = { 'type' => 'resize', 'axis' => axis, 'index' => 1, 'value' => 235 }
    error = SuDoorLayoutTest.reject(session, intent, 'space')
    T.assert_equal([2], error['locks'])
    T.assert_equal(15, error['delta_mm'])
    SuDoorLayoutTest.edit(session, 'lock', axis, 0)
    error = SuDoorLayoutTest.reject(session, intent, 'space')
    T.assert_equal([2, 0], error['locks'])
    T.assert_equal(75, error['delta_mm'])
    SuDoorLayoutTest.reject(session, intent.merge('index' => 0), 'locked')
    SuDoorLayoutTest.edit(session, 'lock', axis, 0, false)
    SuDoorLayoutTest.reject(session, intent.merge('value' => '8 ÷ (2−2)'), 'division_by_zero')
  end
end

T.test('连续选区只均分对应整列或整行，清空选区后同时均分两轴未锁项') do
  session = SuDoorLayoutTest.grid(4, 4)
  %w[col row].each do |axis|
    SuDoorLayoutTest.edit(session, 'resize', axis, 0, 130)
    SuDoorLayoutTest.edit(session, 'lock', axis, 0)
    SuDoorLayoutTest.edit(session, 'resize', axis, 2, 120)
  end
  T.assert(session.apply('type' => 'select', 'ids' => %w[2-3 2-2])['ok'])
  T.assert(session.apply('type' => 'equalize')['ok'])
  T.assert_equal([130, 95, 95, 80], session.state['layout']['widths'])
  T.assert_equal([130, 70, 120, 80], session.state['layout']['heights'])
  T.assert_equal(95, session.state['layout']['doors'][13]['w'])
  T.assert(session.apply('type' => 'equalize', 'ids' => %w[2-1 3-1])['ok'])
  T.assert_equal([130, 95, 95, 80], session.state['layout']['heights'])
  T.assert_equal(95, session.state['layout']['doors'][7]['h'])
  T.assert(session.apply('type' => 'select', 'ids' => [])['ok'])
  T.assert(session.apply('type' => 'equalize')['ok'])
  T.assert_equal([[130, 90, 90, 90]] * 2, session.state['layout'].values_at('widths', 'heights'))
end

T.test('单项、非连续、跨轴、重复、越界和非法选区均不得扩大为整柜') do
  session = SuDoorLayoutTest.grid(3, 3)
  SuDoorLayoutTest.edit(session, 'resize', 'col', 0, 160)
  [%w[1-1], %w[1-1 1-3], %w[1-1 3-1], %w[1-1 2-2], %w[1-1 1-1], %w[3-3 3-4], nil, ''].each do |ids|
    SuDoorLayoutTest.reject(session, { 'type' => 'equalize', 'ids' => ids }, 'selection')
  end
end

T.test('重排将丢失手动比例时先确认，另一轴编辑直接保留') do
  session = SuDoorLayoutTest.grid
  SuDoorLayoutTest.edit(session, 'resize', 'col', 0, 175)
  T.assert(T.set(session, 'rows', 3)['ok'])
  intent = { 'type' => 'set', 'field' => 'cols', 'value' => 4 }
  SuDoorLayoutTest.reject(session, intent, 'confirm_grid')
  T.assert(session.apply(intent.merge('confirmed' => true))['ok'])
  T.assert_equal([100] * 4, session.state['layout']['widths'])
end

T.test('留空总和达到拾取高时即拒绝，延伸不能抵消；拒绝无净尺寸的网格') do
  session = SuDoorLayoutTest.grid
  T.assert(T.set(session, 'blank_bottom', -10)['ok'])
  T.assert(T.set(session, 'extension.top', 18)['ok'])
  SuDoorLayoutTest.reject(session, { 'type' => 'set', 'field' => 'blank_top', 'value' => 410 }, 'blank')
  SuDoorLayoutTest.reject(session, { 'type' => 'set', 'field' => 'vertical_gap', 'value' => 436 }, 'space')
  SuDoorLayoutTest.reject(session, { 'type' => 'flip' }, 'field')
end

T.test('输出契约保留拾取尺寸、实值与最新开向，可 JSON 往返') do
  session = SuDoor::Session.new(T.region(710.85, 275.87))
  { 'cols' => 3, 'rows' => 2, 'blank_top' => -4, 'blank_bottom' => 1,
    'offset' => -18, 'vertical_gap' => 3, 'horizontal_gap' => 4,
    'extension_linked' => false, 'extension.left' => 9 }.each do |field, value|
    T.assert(T.set(session, field, value)['ok'])
  end
  T.assert(session.apply('type' => 'opening', 'id' => '1-1', 'opening' => 'down')['ok'])
  output = session.output
  T.assert_equal(output, JSON.parse(JSON.generate(output)))
  T.assert_equal('su-door/output/v1', output['schema'])
  T.assert_equal('two_points', output['pick_tool'])
  T.assert_equal({ 'w' => 710.85, 'h' => 275.87 }, output['picked_rect_mm'])
  T.assert_equal([3, 2, -4, 1, 18, -18, 6, 12], output.values_at(
    'cols', 'rows', 'top_clearance_mm', 'bottom_clearance_mm', 'thickness_mm',
    'offset_mm', 'door_count', 'mark_line_count'
  ))
  T.assert_equal({ 't' => 0, 'b' => 0, 'l' => 9, 'r' => 0 }, output['ext_mm'])
  T.assert_equal({ 't' => 2, 'b' => 2, 'l' => 2, 'r' => 2, 'h' => 4, 'v' => 3 }, output['gap_mm'])
  door = output['doors'].first
  T.assert_equal(%w[col h_mm label marks_tag row swing w_mm], door.keys.sort)
  T.assert_equal(['1-1', 0, 0, 'down', 'su-door 开向线'], door.values_at('label', 'row', 'col', 'swing', 'marks_tag'))
  T.assert_in_delta(709.85 / 3, door['w_mm'], 1e-10)
  T.assert_in_delta(270.87 / 2, door['h_mm'], 1e-10)
  T.assert_equal(session.state['layout']['doors'].first['w'], door['w_mm'])
end

T.test('直接布局与导出按同一算式解析，不改传入数据') do
  params = SuDoor::Params.defaults.merge(
    'cols' => '1 + 2', 'offset' => '2 - 3 * 4 / 2', 'door_thickness' => '（5 － 2）＊ 6',
    'blank_top' => '-.25', 'extension' => SuDoor::Params.sides('1.5 × 2')
  )
  before = JSON.generate(params)
  layout = SuDoor::Layout.compute(T.region, params)
  output = SuDoor::Layout.export(T.region, params, layout)
  T.assert_equal([3, -4, 18, -0.25], output.values_at('cols', 'offset_mm', 'thickness_mm', 'top_clearance_mm'))
  T.assert_equal([3] * 4, output['ext_mm'].values)
  T.assert_equal(before, JSON.generate(params))
  T.assert_raises(SuDoor::Rejected) { SuDoor::Layout.compute(T.region, params.merge('mount' => 'overlay')) }
end

T.test('全锁允许无关编辑和均分，净宽变化给出差额并保留全部锁') do
  session = SuDoorLayoutTest.grid
  [0, 1].each { |index| SuDoorLayoutTest.edit(session, 'lock', 'col', index) }
  T.assert(T.set(session, 'offset', -8)['ok'])
  T.assert(session.apply('type' => 'equalize')['ok'])
  error = SuDoorLayoutTest.reject(session, { 'type' => 'set', 'field' => 'gap.left', 'value' => 3 }, 'space')
  T.assert_equal(6, error['delta_mm'])
  T.assert_equal([0, 1], error['locks'])
end

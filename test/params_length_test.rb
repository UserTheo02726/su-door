# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/params'

T = SuDoorTest unless defined?(T)

T.test('列宽调整：修改一列到目标值，其余列按原比例分配剩余宽度且总和不变') do
  out = SuDoor::Params.redistribute_length([250.0, 250.0, 264.0], 0, 300.0, 764.0)
  T.assert(out, '应返回调整后的数组')
  T.assert_equal(3, out.size)
  T.assert_in_delta(300.0, out[0], 1e-9)
  T.assert_in_delta(764.0, T.total(out), 1e-9)
  # 剩余 464 按其余两列原宽 250:264 分配
  T.assert_in_delta(464.0 * 250.0 / 514.0, out[1], 1e-9)
  T.assert_in_delta(464.0 * 264.0 / 514.0, out[2], 1e-9)
end

T.test('列宽调整：其余项不相等时保持原比例') do
  out = SuDoor::Params.redistribute_length([100.0, 200.0, 464.0], 0, 200.0, 764.0)
  T.assert(out, '应返回调整后的数组')
  T.assert_in_delta(200.0, out[0], 1e-9)
  T.assert_in_delta(764.0, T.total(out), 1e-9)
  # 剩余 564 按 200:464 分配
  T.assert_in_delta(564.0 * 200.0 / 664.0, out[1], 1e-9)
  T.assert_in_delta(564.0 * 464.0 / 664.0, out[2], 1e-9)
end

T.test('列宽调整：按比例分配后某项不足下限时固定为下限，余量继续在其余项中分配') do
  out = SuDoor::Params.redistribute_length([250.0, 0.2, 513.8], 0, 700.0, 764.0)
  T.assert(out, '应返回调整后的数组')
  T.assert_in_delta(700.0, out[0], 1e-9)
  T.assert_in_delta(1.0, out[1], 1e-9)
  T.assert_in_delta(63.0, out[2], 1e-9)
  T.assert_in_delta(764.0, T.total(out), 1e-9)
end

T.test('列宽调整：超出范围时限制到上下界并保证其余项至少 1mm') do
  high = SuDoor::Params.redistribute_length([250.0, 250.0, 264.0], 0, 2000.0, 764.0)
  T.assert(high, '超上限仍应夹取到最大值')
  T.assert_in_delta(762.0, high[0], 1e-9)
  T.assert_in_delta(1.0, high[1], 1e-9)
  T.assert_in_delta(1.0, high[2], 1e-9)
  T.assert_in_delta(764.0, T.total(high), 1e-9)

  low = SuDoor::Params.redistribute_length([250.0, 250.0, 264.0], 2, -50.0, 764.0)
  T.assert(low, '低于下限应夹取到 1mm')
  T.assert_in_delta(1.0, low[2], 1e-9)
  T.assert_in_delta(763.0, low[0] + low[1], 1e-9)
  # 原本前两项相等，应按原比例继续相等
  T.assert_in_delta(381.5, low[0], 1e-9)
  T.assert_in_delta(381.5, low[1], 1e-9)
  T.assert_in_delta(764.0, T.total(low), 1e-9)
end

T.test('列宽调整：单列时直接占满总宽') do
  T.assert_equal([764.0], SuDoor::Params.redistribute_length([764.0], 0, 300.0, 764.0))
  T.assert_equal([600.0], SuDoor::Params.redistribute_length([0.0], 0, 'abc', 600.0))
end

T.test('列宽调整：非法索引、非法数值、总宽不足时返回 nil') do
  values = [200.0, 300.0, 264.0]
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, -1, 200.0, 764.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, 3, 200.0, 764.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, 1.5, 200.0, 764.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, nil, 200.0, 764.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, 0, 'abc', 764.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, 0, nil, 764.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, 0, 200.0, 0.0))
  T.assert_equal(nil, SuDoor::Params.redistribute_length(values, 0, 200.0, -100.0))
  # 总宽 2.5mm 分给 3 列时每列至少 1mm，无法满足
  T.assert_equal(nil, SuDoor::Params.redistribute_length([1.0, 1.0, 0.5], 0, 1.0, 2.5))
end

T.test('列宽调整：数字字符串可解析，其余项原来非正时按等分处理') do
  out = SuDoor::Params.redistribute_length([200.0, 0.0, 564.0], 0, '300.5', 764.0)
  T.assert(out, '应接受数字字符串')
  T.assert_in_delta(300.5, out[0], 1e-9)
  # 剩余 763.5 - 300.5 = 463.5 由其余两列等分
  T.assert_in_delta(463.5 / 2.0, out[1], 1e-9)
  T.assert_in_delta(463.5 / 2.0, out[2], 1e-9)
  T.assert_in_delta(764.0, T.total(out), 1e-9)
end

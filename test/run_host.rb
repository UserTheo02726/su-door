# frozen_string_literal: true

# 离线宿主测试与纯核心测试和实机入口分别运行。
raise '仅限独立 Ruby 进程' if defined?(Sketchup)

$LOAD_PATH.unshift(File.join(__dir__, 'host_stub'))
require_relative 'host_bridge_test'
require_relative 'swing_overlay_test'

T.test('output/v1 写入计划保留多行差宽、实际开向与正交进退量') do
  session = SuDoor::Session.new(T.region(900.5))
  T.set(session, 'rows', 2)
  T.set(session, 'widths', [447, 447.5])
  T.set(session, 'door_thickness', 21.125)
  session.apply('type' => 'opening', 'id' => '2-2', 'opening' => 'down')
  [-21.125, -18, 0, 3.5].each do |offset|
    T.set(session, 'offset', offset)
    plan = SuDoor::Builder.plan(session)
    T.assert_equal(4, plan.size)
    T.assert_equal([451, 2, 447.5, 357, 'down'], plan.last.values_at('x', 'y', 'w_mm', 'h_mm', 'swing'))
    T.assert_equal([offset, 21.125], plan.last.values_at('offset_mm', 'thickness_mm'))
    T.assert_equal([223.75, 0], plan.last['mark'][1])
  end
end

T.test('第二扇属性写入异常触发一次 abort，不提交，保留当前草稿') do
  session = SuDoor::Session.new(T.region)
  snapshot = JSON.generate(session.state)
  builder = T.failing_builder
  builder.define_singleton_method(:world_transformation) { |_region| nil }
  %i[door_material marking_tag marking_material].each do |name|
    builder.define_singleton_method(name) { |_model| nil }
  end
  groups = []
  builder.define_singleton_method(:add_door) do |*_args|
    group = {}
    group.define_singleton_method(:set_attribute) { |_dict, key, value| self[key] = value }
    groups << group
    group
  end
  builder.define_singleton_method(:add_mark) { |*_args| nil }
  error = T.assert_raises(RuntimeError) { T.build(session, builder: builder) }
  T.assert_equal('第二扇写入失败', error.message)
  T.assert_equal(2, groups.size)
  T.assert_equal('left', groups.first['opening'])
  T.assert_equal(%i[start abort], Sketchup.active_model.operations)
  T.assert_equal(snapshot, JSON.generate(session.state))
end

puts SuDoorTest.report
exit(SuDoorTest.failed.empty?)

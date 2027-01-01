# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/main'

# 外部组带平移与旋转，用来验证编辑上下文中的世界坐标换算。
def edit_context_outer(model)
  outer_tf = Geom::Transformation.translation([100.0, 200.0, 0.0]) *
             Geom::Transformation.rotation(ORIGIN, Z_AXIS, 30.degrees)
  model.start_operation('su-door 测试外部组', true)
  outer = model.entities.add_group
  outer.name = 'su-door 测试外部组'
  outer.transformation = outer_tf
  outer.entities.add_line(Geom::Point3d.new(0, 0, 0), Geom::Point3d.new(1, 0, 0))
  model.commit_operation
  [outer, outer_tf]
end

def edit_context_cleanup(model, outer)
  model.active_path = nil if model.active_path
  model.start_operation('su-door 清理外部组', true)
  outer.erase! if outer.valid?
  model.commit_operation
end

T.test('独立组内生成，退出编辑层后世界坐标仍正确') do
  model = Sketchup.active_model
  outer, outer_tf = edit_context_outer(model)
  begin
    model.active_path = [outer]
    T.assert(!SuDoor::Reference.shared?(model))
    T.build(SuDoor::Session.new(T.region))
    doors = outer.entities.grep(Sketchup::Group)
    T.assert_equal(2, doors.size)
    first = doors.find { |group| group.name == '门板 1-1 左开' }
    T.assert(SuDoor::Builder.solid?(first.entities.grep(Sketchup::Group).first))
    model.active_path = nil
    T.assert(T.p_close?((outer_tf * first.transformation).origin, T.mm_point(2, 0, 2)))
  ensure
    edit_context_cleanup(model, outer)
  end
end

T.test('组内单步撤销只移除本批门扇') do
  model = Sketchup.active_model
  outer, = edit_context_outer(model)
  begin
    model.active_path = [outer]
    T.build(SuDoor::Session.new(T.region))
    doors = outer.entities.grep(Sketchup::Group)
    T.assert_equal(2, doors.size)
    Sketchup.undo
    T.assert(outer.valid?)
    T.assert(doors.none?(&:valid?))
  ensure
    edit_context_cleanup(model, outer)
  end
end

T.test('共享组件定义内部禁止写入，外部可读其参考面') do
  model = Sketchup.active_model
  model.start_operation('su-door 共享组件测试', true)
  definition = model.definitions.add('su-door 共享参考面')
  face = definition.entities.add_face(T.rect_points(0, 0, 900, 720))
  first = model.entities.add_instance(definition, Geom::Transformation.new)
  model.entities.add_instance(definition, Geom::Transformation.translation([50, 0, 0]))
  model.commit_operation
  begin
    T.assert(SuDoor::PickGeometry.validate_face(face, first.transformation)[:ok])
    T.assert(!SuDoor::Reference.shared?(model))
    model.active_path = [first]
    ref = SuDoor::Reference.new(model, T.region)
    error = T.assert_raises(SuDoor::Rejected) { ref.check! }
    T.assert_equal('shared', error.details['code'])
    T.assert(error.details['message'].include?('退出共享组件'))
    T.assert_raises(SuDoor::Rejected) { T.build(SuDoor::Session.new(T.region)) }
    T.assert_equal(0, definition.entities.grep(Sketchup::Group).size)
  ensure
    ref&.close
    model.active_path = nil
    # 撤销退出编辑层会重新进入共享定义，显式清理测试定义及其实例。
    model.start_operation('su-door 清理共享组件', true)
    model.definitions.remove(definition)
    model.commit_operation
    T.assert_equal(nil, model.active_path)
  end
end

T.test('拾取后参考组移动，提交前拒绝旧位置') do
  model = Sketchup.active_model
  outer, = edit_context_outer(model)
  begin
    edge = outer.entities.grep(Sketchup::Edge).first
    ids = [[outer.persistent_id, edge.persistent_id]]
    ref = SuDoor::Reference.new(model, T.region.merge('reference_ids' => ids))
    ref.check!
    model.start_operation('su-door 测试移动参考组', true)
    outer.transformation = Geom::Transformation.translation([50, 0, 0])
    model.commit_operation
    error = T.assert_raises(SuDoor::Rejected) { ref.check! }
    T.assert_equal('reference', error.details['code'])
  ensure
    ref&.close
    edit_context_cleanup(model, outer)
  end
end

T.test('切换编辑上下文后拒绝旧取区') do
  model = Sketchup.active_model
  outer, = edit_context_outer(model)
  begin
    ref = SuDoor::Reference.new(model, T.region)
    model.active_path = [outer]
    error = T.assert_raises(SuDoor::Rejected) { ref.check! }
    T.assert_equal('context', error.details['code'])
  ensure
    ref&.close
    edit_context_cleanup(model, outer)
  end
end

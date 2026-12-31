# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/builder'

T = SuDoorTest unless defined?(T)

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

def edit_context_build(model, name)
  space = T.frame_space(600.0, 800.0)
  params = SuDoor::Params.build(
    space,
    prefs: { 'cols' => 2, 'rows' => 1, 'cabinet_name' => name },
    depth: 550.0
  )
  layout = SuDoor::Layout.compute(space, params)
  T.assert(layout[:ok], layout[:errors].join('；'))
  result = SuDoor::Builder.build(model, space, params, layout)
  T.assert(result[:ok], result[:error].to_s)
  [space, result[:group]]
end

def edit_context_cleanup(model, outer)
  model.active_path = nil if model.active_path
  model.start_operation('su-door 清理外部组', true)
  outer.erase! if outer.valid?
  model.commit_operation
end

T.test('编辑上下文：在组内生成时父组位于该组内，关闭后世界坐标与区域重合') do
  model = Sketchup.active_model
  outer, outer_tf = edit_context_outer(model)
  begin
    T.assert(outer.valid?, '带几何的外部组应在提交后保持有效')
    model.active_path = [outer]

    # 编辑上下文中 SketchUp 的 active_entities API 直接使用世界坐标：
    # Builder 按世界坐标设置父组变换，关闭编辑上下文时由 SketchUp 换算为相对外部组的局部变换。
    space, parent = edit_context_build(model, '上下文柜')
    T.assert(parent.valid?, '父组应有效')
    T.assert(outer.entities.grep(Sketchup::Group).include?(parent), '父组应创建在当前编辑的组内')
    T.assert(!model.entities.grep(Sketchup::Group).include?(parent), '父组不应出现在模型根层')

    world_tf = SuDoor::Builder.world_transformation(space)
    T.assert_equal(world_tf.to_a.map { |v| v.round(6) }, parent.transformation.to_a.map { |v| v.round(6) },
                   '编辑上下文中父组变换应按世界坐标解释')

    model.active_path = nil
    parent_world = outer_tf * parent.transformation
    local_corner = Geom::Point3d.new(SuDoor.mm_to_inch(-16.0), SuDoor.mm_to_inch(400.0), 0.0)
    expected = local_corner.transform(world_tf)
    actual = local_corner.transform(parent_world)
    T.assert(T.p_close?(actual, expected, 0.01),
             "关闭编辑上下文后父组世界坐标应不变，期望 #{expected.to_a.inspect}，实际 #{actual.to_a.inspect}")

    door = parent.entities.grep(Sketchup::Group).find { |g| g.get_attribute('su-door', 'kind') == 'door' }
    T.assert(door, '应生成门板子组')
    T.assert(door.definition.manifold?, '门板应为封闭实体')
  ensure
    edit_context_cleanup(model, outer)
  end
end

T.test('编辑上下文：在组内生成仍是单步撤销，一次 undo 只移除生成的父组') do
  model = Sketchup.active_model
  outer, = edit_context_outer(model)
  begin
    model.active_path = [outer]
    _space, parent = edit_context_build(model, '上下文撤销柜')
    T.assert(parent.valid?, '父组应有效')

    Sketchup.undo
    T.assert(!parent.valid?, '撤销后生成的父组应被移除')
    T.assert(outer.valid?, '撤销不应移除外部组')
  ensure
    edit_context_cleanup(model, outer)
  end
end

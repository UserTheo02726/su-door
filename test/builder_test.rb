# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/host/builder'
require_relative '../su_door/host/reference'

T.test('延伸 18 mm 生成 6 个独立实体，尺寸、净体积、开向、属性和批次可读，整批单步撤销') do
  model = Sketchup.active_model
  before = model.entities.size
  session = SuDoor::Session.new(T.region(764.0, 1084.0))
  T.set(session, 'extension.left', 18)
  T.set(session, 'cols', 3)
  T.set(session, 'rows', 2)
  session.check_generation!(6)
  result = T.build(session)
  begin
    doors = model.selection.grep(Sketchup::Group)
    T.assert_equal(6, result['count'])
    T.assert_equal(6, doors.size)
    T.assert_equal(before + 6, model.entities.size)
    ids = doors.map do |group|
      body = group.entities.grep(Sketchup::Group).fetch(0)
      T.assert(SuDoor::Builder.solid?(body))
      edges = group.entities.grep(Sketchup::Edge)
      T.assert_equal(2, edges.size)
      edges.each do |edge|
        T.assert_equal([0, 0, 0], edge.material.color.to_a.first(3))
        T.assert_equal('Dash', edge.layer.line_style.name)
        T.assert_equal('opening', edge.layer.get_attribute('su-door', 'role'))
        T.assert(edge.layer != body.layer)
        edge.vertices.each { |v| T.assert_in_delta(18, SuDoor.inch_to_mm(v.position.z), 1e-6) }
      end
      T.assert_in_delta(264.0 * 557.0 * 18.0 / 25.4**3, body.volume, 0.01)
      attrs = group.attribute_dictionary('su-door')
      T.assert_equal(%w[batch_id door_id opening schema_version size_mm], attrs.keys.sort)
      T.assert_equal(result['batch_id'], attrs['batch_id'])
      T.assert_equal(1, attrs['schema_version'])
      T.assert_equal({ 'w' => 264.0, 'h' => 557.0, 'thickness' => 18.0 }, JSON.parse(attrs['size_mm']))
      attrs['door_id']
    end
    T.assert_equal(6, ids.uniq.size)
    first = doors.find { |door| door.name == '门板 1-1 左开' }
    T.assert_equal('left', first.get_attribute('su-door', 'opening'))
    T.assert(T.p_close?(first.transformation.origin, T.mm_point(-16.0, 0.0, 543.0)))
    corner = T.mm_point(264.0, 557.0, 18.0).transform(first.transformation)
    T.assert(T.p_close?(corner, T.mm_point(248.0, -18.0, 1100.0)))
  ensure
    Sketchup.undo
  end
  T.assert_equal(before, model.entities.size)
  T.assert(doors.none?(&:valid?))
end

T.test('精确值写入属性，门板与预览同宽') do
  session = SuDoor::Session.new(T.region(710.85, 275.87))
  T.set(session, 'extension.left', 18)
  T.set(session, 'cols', 4)
  T.set(session, 'door_thickness', 18.1234)
  T.build(session)
  begin
    door = Sketchup.active_model.selection.first
    size = JSON.parse(door.get_attribute('su-door', 'size_mm'))
    T.assert_in_delta(184.2125, size['w'], 1e-10)
    T.assert_equal(18.1234, size['thickness'])
    T.assert_in_delta(184.2125, SuDoor.inch_to_mm(door.definition.bounds.width), 1e-6)
  ensure
    Sketchup.undo
  end
end

[-18.0, -21.0, 4.5].each do |offset|
  T.test("output/v1 进退量 #{offset} mm 沿拾取法线定位背面，正面及开向线再加厚度") do
    session = SuDoor::Session.new(T.region)
    T.set(session, 'offset', offset)
    T.build(session)
    begin
      door = Sketchup.active_model.selection.find { |group| group.name == '门板 1-1 左开' }
      T.assert(T.p_close?(door.transformation.origin, T.mm_point(2, -offset, 2)))
      front = T.mm_point(0, 0, 18).transform(door.transformation)
      T.assert(T.p_close?(front, T.mm_point(2, -offset - 18, 2)))
      door.entities.grep(Sketchup::Edge).each do |edge|
        edge.vertices.each do |vertex|
          point = vertex.position.transform(door.transformation)
          T.assert_in_delta(-offset - 18, SuDoor.inch_to_mm(point.y), 1e-6)
        end
      end
    ensure
      Sketchup.undo
    end
  end
end

T.test('第二扇写属性失败时回滚整批实体及新增材质') do
  model = Sketchup.active_model
  before = [model.entities.size, model.materials.size, model.layers.size]
  error = T.assert_raises(RuntimeError) { T.build(SuDoor::Session.new(T.region), builder: T.failing_builder) }
  T.assert_equal('第二扇写入失败', error.message)
  T.assert_equal(before, [model.entities.size, model.materials.size, model.layers.size])
end

T.test('同名材质已有颜色保持原值') do
  model = Sketchup.active_model
  model.start_operation('su-door 测试材质', true)
  material = model.materials.add(SuDoor::Builder::DOOR_MATERIAL)
  material.color = Sketchup::Color.new(10, 20, 30)
  model.commit_operation
  begin
    T.build(SuDoor::Session.new(T.region))
    T.assert_equal([10, 20, 30], material.color.to_a.first(3))
    Sketchup.undo
  ensure
    Sketchup.undo
  end
end

T.test('用户同名标签和辅助线保留不动，开向线使用独立标签，一步撤销完整还原') do
  model = Sketchup.active_model
  model.start_operation('su-door 用户标签测试', true)
  existing = model.layers.add('门板开向')
  existing.line_style = model.line_styles['Dot']
  guide = model.entities.add_cline(ORIGIN, X_AXIS)
  guide.layer = existing
  model.commit_operation
  begin
    before = model.layers.size
    session = SuDoor::Session.new(T.region)
    session.apply('type' => 'opening', 'id' => '1-1', 'opening' => 'up')
    T.build(session)
    begin
      group = model.selection.find { |item| item.name == '门板 1-1 上翻' }
      lines = group.entities.grep(Sketchup::Edge)
      T.assert_equal(2, lines.size)
      T.assert_equal(before + 1, model.layers.size)
      T.assert_equal(1, lines.map(&:layer).uniq.size)
      T.assert(lines.first.layer != existing)
      T.assert_equal('Dot', existing.line_style.name)
      T.assert_equal(existing, guide.layer)
      actual = lines.flat_map { |edge| edge.vertices }.uniq.map(&:position)
      expected = [T.mm_point(0, 0, 18), T.mm_point(223.5, 716, 18), T.mm_point(447, 0, 18)]
      T.assert(T.same_point_set?(actual, expected))
      T.assert_equal([], group.entities.grep(Sketchup::ConstructionLine))
    ensure
      Sketchup.undo
    end
    T.assert_equal(before, model.layers.size)
    T.assert(guide.valid? && existing.valid?)
  ensure
    Sketchup.undo
  end
end

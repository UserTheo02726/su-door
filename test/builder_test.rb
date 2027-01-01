# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/host/builder'
require_relative '../su_door/host/reference'

T.test('延伸 18 mm 生成单层实体总组，无材质与开向线，属性、swing、比例约束可读，整批单步撤销') do
  model = Sketchup.active_model
  before_entities = model.entities.size
  before_materials = model.materials.size
  before_layers = model.layers.size
  session = SuDoor::Session.new(T.region(764.0, 1084.0))
  T.set(session, 'extension.left', 18)
  T.set(session, 'cols', 3)
  T.set(session, 'rows', 2)
  session.check_generation!(6)
  result = T.build(session)
  begin
    T.assert_equal(6, result['count'])
    T.assert_equal(before_entities + 1, model.entities.size)
    T.assert_equal(before_materials, model.materials.size)
    T.assert_equal(before_layers, model.layers.size)
    T.assert_equal(nil, model.layers['门板开向'])
    container = model.selection.grep(Sketchup::Group).fetch(0)
    T.assert_equal('门板组', container.name)
    T.assert_equal(nil, container.material)
    T.assert_equal(120, container.definition.behavior.no_scale_mask)
    T.assert_equal(SuDoor::Builder::DOOR_NO_SCALE_MASK, container.definition.behavior.no_scale_mask)
    doors = container.entities.grep(Sketchup::Group)
    T.assert_equal(6, doors.size)
    T.assert_equal(doors.size, container.entities.size)
    ids = doors.map do |group|
      T.assert_equal(0, group.entities.grep(Sketchup::Group).size)
      T.assert_equal(0, group.entities.grep(Sketchup::ConstructionLine).size)
      T.assert_equal(12, group.entities.grep(Sketchup::Edge).size)
      T.assert_equal(6, group.entities.grep(Sketchup::Face).size)
      T.assert(SuDoor::Builder.solid?(group))
      T.assert_equal(nil, group.material)
      group.entities.grep(Sketchup::Face).each { |face| T.assert_equal(nil, face.material) }
      group.entities.grep(Sketchup::Edge).each do |edge|
        T.assert_equal(nil, edge.material)
        T.assert(edge.layer.get_attribute('su-door', 'role') != 'opening')
        T.assert(edge.layer.line_style&.name != 'Dash')
      end
      T.assert_equal(120, group.definition.behavior.no_scale_mask)
      T.assert_equal(SuDoor::Builder::DOOR_NO_SCALE_MASK, group.definition.behavior.no_scale_mask)
      bounds = group.definition.bounds
      T.assert_in_delta(264.0, SuDoor.inch_to_mm(bounds.width), 1e-6)
      T.assert_in_delta(557.0, SuDoor.inch_to_mm(bounds.height), 1e-6)
      T.assert_in_delta(18.0, SuDoor.inch_to_mm(bounds.depth), 1e-6)
      T.assert_in_delta(264.0 * 557.0 * 18.0 / 25.4**3, group.volume, 0.01)
      attrs = group.attribute_dictionary('su-door')
      T.assert_equal(%w[batch_id door_id opening schema_version size_mm swing], attrs.keys.sort)
      T.assert_equal(result['batch_id'], attrs['batch_id'])
      T.assert_equal(1, attrs['schema_version'])
      T.assert_equal({ 'w' => 264.0, 'h' => 557.0, 'thickness' => 18.0 }, JSON.parse(attrs['size_mm']))
      T.assert(%w[left right up down].include?(attrs['swing']))
      T.assert_equal(attrs['swing'], attrs['opening'])
      attrs['door_id']
    end
    T.assert_equal(6, ids.uniq.size)
    first = doors.find { |door| door.name == '门板 1-1 左开' }
    T.assert_equal('left', first.get_attribute('su-door', 'swing'))
    T.assert(T.p_close?(first.transformation.origin, T.mm_point(-16.0, 0.0, 543.0)))
    corner = T.mm_point(264.0, 557.0, 18.0).transform(first.transformation)
    T.assert(T.p_close?(corner, T.mm_point(248.0, -18.0, 1100.0)))
  ensure
    Sketchup.undo
  end
  T.assert_equal(before_entities, model.entities.size)
  T.assert_equal(before_materials, model.materials.size)
  T.assert_equal(before_layers, model.layers.size)
  T.assert(doors.none?(&:valid?))
end

T.test('斜向拾取面下总组局部三轴与拾取面一致且门板只平移定位') do
  base = T.region
  u = [0.6, 0.8, 0.0]
  v = [-0.8, 0.6, 0.0]
  n = [0.0, 0.0, 1.0]
  region = base.merge('u' => u, 'v' => v, 'n' => n)
  session = SuDoor::Session.new(region)
  expected = SuDoor::Builder.world_transformation(region)
  T.build(session)
  begin
    container = Sketchup.active_model.selection.grep(Sketchup::Group).fetch(0)
    T.assert_equal(120, container.definition.behavior.no_scale_mask)
    T.assert_equal(SuDoor::Builder::DOOR_NO_SCALE_MASK, container.definition.behavior.no_scale_mask)
    actual = container.transformation
    T.assert(T.p_close?(actual.origin, expected.origin))
    %i[xaxis yaxis zaxis].each do |axis_name|
      actual_axis = actual.public_send(axis_name)
      expected_axis = expected.public_send(axis_name)
      T.assert_in_delta(expected_axis.x, actual_axis.x, 1e-9)
      T.assert_in_delta(expected_axis.y, actual_axis.y, 1e-9)
      T.assert_in_delta(expected_axis.z, actual_axis.z, 1e-9)
    end
    identity_axes = { xaxis: [1.0, 0.0, 0.0], yaxis: [0.0, 1.0, 0.0], zaxis: [0.0, 0.0, 1.0] }
    container.entities.grep(Sketchup::Group).each do |door|
      identity_axes.each do |axis_name, expected_values|
        axis = door.transformation.public_send(axis_name)
        [axis.x, axis.y, axis.z].zip(expected_values).each do |actual_value, expected_value|
          T.assert_in_delta(expected_value, actual_value, 1e-9)
        end
      end
      T.assert_equal(120, door.definition.behavior.no_scale_mask)
    end
  ensure
    Sketchup.undo
  end
end

T.test('精确值写入属性，门板与预览同宽') do
  session = SuDoor::Session.new(T.region(710.85, 275.87))
  T.set(session, 'extension.left', 18)
  T.set(session, 'cols', 4)
  T.set(session, 'door_thickness', 18.1234)
  T.build(session)
  begin
    container = Sketchup.active_model.selection.grep(Sketchup::Group).fetch(0)
    door = container.entities.grep(Sketchup::Group).fetch(0)
    size = JSON.parse(door.get_attribute('su-door', 'size_mm'))
    T.assert_in_delta(184.2125, size['w'], 1e-10)
    T.assert_equal(18.1234, size['thickness'])
    T.assert_in_delta(184.2125, SuDoor.inch_to_mm(door.definition.bounds.width), 1e-6)
    T.assert_equal(120, door.definition.behavior.no_scale_mask)
  ensure
    Sketchup.undo
  end
end

[-18.0, -21.0, 4.5].each do |offset|
  T.test("output/v1 进退量 #{offset} mm 沿拾取法线定位背面，正面按厚度外伸") do
    session = SuDoor::Session.new(T.region)
    T.set(session, 'offset', offset)
    T.build(session)
    begin
      container = Sketchup.active_model.selection.grep(Sketchup::Group).fetch(0)
      door = container.entities.grep(Sketchup::Group).find { |group| group.name == '门板 1-1 左开' }
      T.assert(T.p_close?(door.transformation.origin, T.mm_point(2, -offset, 2)))
      front = T.mm_point(0, 0, 18).transform(door.transformation)
      T.assert(T.p_close?(front, T.mm_point(2, -offset - 18, 2)))
      vertices = door.entities.grep(Sketchup::Edge).flat_map(&:vertices).uniq
      ys = vertices.map { |vertex| SuDoor.inch_to_mm(vertex.position.transform(door.transformation).y) }
      T.assert_in_delta(-offset - 18, ys.min, 1e-6)
      T.assert_in_delta(-offset, ys.max, 1e-6)
    ensure
      Sketchup.undo
    end
  end
end

T.test('第二扇写属性失败时回滚整批实体、材质与标签') do
  model = Sketchup.active_model
  before = [model.entities.size, model.materials.size, model.layers.size]
  error = T.assert_raises(RuntimeError) { T.build(SuDoor::Session.new(T.region), builder: T.failing_builder) }
  T.assert_equal('第二扇写入失败', error.message)
  T.assert_equal(before, [model.entities.size, model.materials.size, model.layers.size])
end

T.test('生成不创建材质且不改动已有同名材质') do
  model = Sketchup.active_model
  model.start_operation('su-door 测试材质', true)
  material = model.materials.add('su-door 门板')
  material.color = Sketchup::Color.new(10, 20, 30)
  model.commit_operation
  begin
    before = model.materials.size
    T.build(SuDoor::Session.new(T.region))
    T.assert_equal(before, model.materials.size)
    T.assert_equal([10, 20, 30], material.color.to_a.first(3))
    container = model.selection.grep(Sketchup::Group).fetch(0)
    door = container.entities.grep(Sketchup::Group).fetch(0)
    T.assert_equal(nil, door.material)
    T.assert(door.entities.grep(Sketchup::Face).all? { |face| face.material.nil? })
    Sketchup.undo
  ensure
    Sketchup.undo
  end
end

T.test('用户同名标签和辅助线保留不动，生成不新增开向标签或虚线边线') do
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
      container = model.selection.grep(Sketchup::Group).fetch(0)
      group = container.entities.grep(Sketchup::Group).find { |item| item.name == '门板 1-1 上翻' }
      T.assert(group)
      T.assert_equal('up', group.get_attribute('su-door', 'swing'))
      T.assert_equal(before, model.layers.size)
      T.assert_equal(existing, model.layers['门板开向'])
      T.assert_equal('Dot', existing.line_style.name)
      T.assert_equal(existing, guide.layer)
      T.assert_equal(0, group.entities.grep(Sketchup::Group).size)
      T.assert_equal(0, group.entities.grep(Sketchup::ConstructionLine).size)
      T.assert(group.entities.grep(Sketchup::Edge).all? do |edge|
        edge.layer != existing && edge.layer.line_style&.name != 'Dash'
      end)
    ensure
      Sketchup.undo
    end
    T.assert_equal(before, model.layers.size)
    T.assert(guide.valid? && existing.valid?)
  ensure
    Sketchup.undo
  end
end

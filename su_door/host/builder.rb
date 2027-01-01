# frozen_string_literal: true

require 'json'
require 'securerandom'
require_relative '../core/session'

module SuDoor
  module Builder
    DICT = 'su-door'
    SCHEMA_VERSION = 1
    OPENING_LABELS = { 'left' => '左开', 'right' => '右开', 'up' => '上翻', 'down' => '下翻' }.freeze
    DOOR_NO_SCALE_MASK = (1 << 3) | (1 << 4) | (1 << 5) | (1 << 6)

    module_function

    # v1 不重复存放坐标和折线，按同一快照的门扇标识关联已校验的布局。
    def plan(session)
      state = session.state
      output = session.output
      raise Rejected.new('invalid', 'schema') unless output['schema'] == 'su-door/output/v1'

      back, thickness = output.values_at('offset_mm', 'thickness_mm')
      layout = state.fetch('layout').fetch('doors')
      unless output['door_count'] == layout.size && output['doors'].size == layout.size &&
             output['mark_line_count'] == 2 * layout.size
        raise Rejected.new('count', 'grid')
      end

      output.fetch('doors').map.with_index do |door, i|
        cell = layout.fetch(i)
        unless door['label'] == cell['id'] && cell['mark'].size == 3 &&
               cell['z0'] == back && cell['z1'] == back + thickness
          raise Rejected.new('door', door['label'])
        end
        door.merge('x' => cell['x'], 'y' => cell['y'], 'mark' => cell['mark'],
                   'offset_mm' => back, 'thickness_mm' => thickness)
      end
    end

    def build(session, reference)
      reference.check!
      model = Sketchup.active_model
      doors = plan(session)
      frame = world_transformation(session.state.fetch('region'))
      batch = SecureRandom.uuid
      groups = []
      raise '无法启动生成操作' unless model.start_operation('su-door 生成柜门', true)

      begin
        target_entities = model.active_entities
        container = nil
        door_frame = frame
        if target_entities.respond_to?(:add_group)
          container = target_entities.add_group
          container.name = '门板组'
          container.transformation = frame
          container.definition.behavior.no_scale_mask = DOOR_NO_SCALE_MASK
          target_entities = container.entities
          door_frame = Geom::Transformation.new
        end
        doors.each do |door|
          group = add_door(target_entities, door_frame, door, nil)
          write_attributes(group, door, batch)
          groups << group
        end
        raise '无法提交门板' unless model.commit_operation
      rescue StandardError
        model.abort_operation
        raise
      end

      # 提交后的选择反馈不能把已成功的生成报告为失败并引发重复生成。
      select_groups(model, container ? [container] : groups)
      { 'batch_id' => batch, 'count' => groups.size }
    end

    def world_transformation(region)
      origin = Geom::Point3d.new(region.fetch('origin_mm').map { |mm| SuDoor.mm_to_inch(mm) })
      Geom::Transformation.axes(origin, region.fetch('u'), region.fetch('v'), region.fetch('n'))
    end

    def placement(frame, door)
      offset = door.values_at('x', 'y', 'offset_mm').map { |mm| SuDoor.mm_to_inch(mm) }
      frame * Geom::Transformation.translation(offset)
    end

    def corners(door, depth)
      width = SuDoor.mm_to_inch(door['w_mm'])
      height = SuDoor.mm_to_inch(door['h_mm'])
      z = SuDoor.mm_to_inch(depth)
      [[0, 0, z], [width, 0, z], [width, height, z], [0, height, z]]
    end

    # 预览工具用正面厚度平面上的三个开向参考点绘制虚线，不写入模型实体。
    def mark_points(door)
      z = SuDoor.mm_to_inch(door['thickness_mm'])
      door.fetch('mark').map do |x, y|
        Geom::Point3d.new(SuDoor.mm_to_inch(x), SuDoor.mm_to_inch(y), z)
      end
    end

    def add_door(entities, frame, door, _material = nil)
      group = entities.add_group
      group.name = "门板 #{door['label']} #{OPENING_LABELS.fetch(door['swing'])}"
      group.transformation = placement(frame, door)
      face = group.entities.add_face(corners(door, 0))
      raise '无法创建门板底面' unless face

      face.reverse! if face.normal.z.negative?
      face.pushpull(SuDoor.mm_to_inch(door['thickness_mm']))
      raise '无法构建封闭实体' unless solid?(group)

      group.definition.behavior.no_scale_mask = DOOR_NO_SCALE_MASK
      group
    rescue StandardError => e
      raise "门板 #{door['label']}（#{door['w_mm']} × #{door['h_mm']} mm）生成失败，#{e.message}"
    end

    # ComponentDefinition#manifold? 从 SketchUp 2026.2 起可用。
    def solid?(group)
      definition = group.definition
      definition.respond_to?(:manifold?) ? definition.manifold? : group.manifold?
    end

    def write_attributes(group, door, batch)
      size = { 'w' => door['w_mm'], 'h' => door['h_mm'], 'thickness' => door['thickness_mm'] }
      group.set_attribute(DICT, 'schema_version', SCHEMA_VERSION)
      group.set_attribute(DICT, 'batch_id', batch)
      group.set_attribute(DICT, 'door_id', "#{batch}/#{door.fetch('label')}")
      group.set_attribute(DICT, 'size_mm', JSON.generate(size))
      group.set_attribute(DICT, 'swing', door.fetch('swing'))
      group.set_attribute(DICT, 'opening', door.fetch('swing'))
    end

    def select_groups(model, groups)
      model.selection.clear
      model.selection.add(groups)
    rescue StandardError => e
      warn "[su-door] 门板已生成，选中失败：#{e.message}"
    end
  end
end

# frozen_string_literal: true

require 'json'
require 'securerandom'
require_relative '../core/session'

module SuDoor
  module Builder
    DICT = 'su-door'
    SCHEMA_VERSION = 1
    DOOR_MATERIAL = 'su-door 门板'
    DOOR_COLOR = [226, 208, 182].freeze
    MARK_TAG = '门板开向'
    OPENING_LABELS = { 'left' => '左开', 'right' => '右开', 'up' => '上翻', 'down' => '下翻' }.freeze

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
        material = door_material(model)
        tag = marking_tag(model)
        ink = marking_material(model)
        doors.each do |door|
          group = add_door(model.active_entities, frame, door, material)
          add_mark(group, door, tag, ink)
          write_attributes(group, door, batch)
          groups << group
        end
        raise '无法提交门板' unless model.commit_operation
      rescue StandardError
        model.abort_operation
        raise
      end

      # 提交后的选择反馈不能把已成功的生成报告为失败并引发重复生成。
      select_groups(model, groups)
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

    def add_door(entities, frame, door, material)
      group = entities.add_group
      group.name = "门板 #{door['label']} #{OPENING_LABELS.fetch(door['swing'])}"
      group.transformation = placement(frame, door)
      # 开向线留在门扇容器里，实体单独成组，避免线段切开门面或破坏封闭性。
      body = group.entities.add_group
      body.name = '门板实体'
      body.layer = entities.model.layers[0]
      face = body.entities.add_face(corners(door, 0))
      raise '无法创建门板底面' unless face

      face.reverse! if face.normal.z.negative?
      face.pushpull(SuDoor.mm_to_inch(door['thickness_mm']))
      raise '无法构建封闭实体' unless solid?(body)

      group.material = material
      group
    rescue StandardError => e
      raise "门板 #{door['label']}（#{door['w_mm']} × #{door['h_mm']} mm）生成失败，#{e.message}"
    end

    def marking_tag(model)
      layers = model.layers
      owned = layers.find do |layer|
        layer.get_attribute(DICT, 'role') == 'opening' && layer.line_style&.name == 'Dash'
      end
      return owned if owned

      name = MARK_TAG
      suffix = 1
      while layers[name]
        name = "#{MARK_TAG} (su-door #{suffix})"
        suffix += 1
      end
      style = model.line_styles['Dash']
      raise '当前模型中找不到虚线线型' unless style

      layer = layers.add(name)
      layer.set_attribute(DICT, 'role', 'opening')
      layer.line_style = style
      layer.color = Sketchup::Color.new(0, 0, 0)
      layer
    end

    def marking_material(model)
      owned = model.materials.find do |material|
        material.get_attribute(DICT, 'role') == 'opening' && material.color.to_a.first(3) == [0, 0, 0]
      end
      return owned if owned

      material = model.materials.add('su-door 开向线')
      material.set_attribute(DICT, 'role', 'opening')
      material.color = Sketchup::Color.new(0, 0, 0)
      material
    end

    def mark_points(door)
      z = SuDoor.mm_to_inch(door['thickness_mm'])
      door.fetch('mark').map do |x, y|
        Geom::Point3d.new(SuDoor.mm_to_inch(x), SuDoor.mm_to_inch(y), z)
      end
    end

    def add_mark(group, door, tag, ink)
      mark_points(door).each_cons(2) do |a, b|
        edge = group.entities.add_line(a, b)
        raise "门板 #{door['label']} 的开向线创建失败" unless edge&.valid?

        edge.layer = tag
        edge.material = ink
      end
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
      group.set_attribute(DICT, 'opening', door.fetch('swing'))
    end

    def door_material(model)
      existing = model.materials[DOOR_MATERIAL]
      return existing if existing

      material = model.materials.add(DOOR_MATERIAL)
      material.color = Sketchup::Color.new(*DOOR_COLOR)
      material
    end

    def select_groups(model, groups)
      model.selection.clear
      model.selection.add(groups)
    rescue StandardError => e
      warn "[su-door] 门板已生成，选中失败：#{e.message}"
    end
  end
end

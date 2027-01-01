# frozen_string_literal: true

require 'json'
require 'securerandom'
require_relative '../version'

module SuDoor
  module Builder
    DICT = 'su-door'
    SCHEMA_VERSION = 1
    DOOR_MATERIAL = 'su-door 门板'
    DOOR_COLOR = [226, 208, 182].freeze
    MARK_TAG = '门板开向'
    OPENING_LABELS = { 'left' => '左开', 'right' => '右开', 'up' => '上翻', 'down' => '下翻' }.freeze

    module_function

    # 调用方已复核取区和布局。所有模型变更都在同一操作中完成。
    def build(state)
      model = Sketchup.active_model
      frame = world_transformation(state.fetch('region'))
      batch = SecureRandom.uuid
      groups = []
      raise '无法启动生成操作' unless model.start_operation('su-door 生成柜门', true)

      begin
        material = door_material(model)
        tag = marking_tag(model)
        state.fetch('layout').fetch('doors').each do |door|
          group = add_door(model.active_entities, frame, door, state['params']['door_thickness'], material)
          add_mark(group, door, state['params']['door_thickness'], tag)
          write_attributes(group, door, state.fetch('params'), batch)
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

    def add_door(entities, frame, door, thickness, material)
      group = entities.add_group
      group.name = "门板 #{door['id']} #{OPENING_LABELS.fetch(door['opening'])}"
      offset = door.values_at('x', 'y', 'z0').map { |mm| SuDoor.mm_to_inch(mm) }
      group.transformation = frame * Geom::Transformation.translation(offset)
      # 开向线留在门扇容器里，实体单独成组，避免线段切开门面或破坏封闭性。
      body = group.entities.add_group
      body.name = '门板实体'
      body.layer = entities.model.layers[0]
      width = SuDoor.mm_to_inch(door['w'])
      height = SuDoor.mm_to_inch(door['h'])
      face = body.entities.add_face([0, 0, 0], [width, 0, 0], [width, height, 0], [0, height, 0])
      raise '无法创建门板底面' unless face

      face.reverse! if face.normal.z.negative?
      face.pushpull(SuDoor.mm_to_inch(thickness))
      raise '无法构建封闭实体' unless solid?(body)

      group.material = material
      group
    rescue StandardError => e
      raise "门板 #{door['id']}（#{door['w']} × #{door['h']} mm）生成失败，#{e.message}"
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
      layer
    end

    def add_mark(group, door, thickness, tag)
      points = door.fetch('mark').map do |x, y|
        Geom::Point3d.new(SuDoor.mm_to_inch(x), SuDoor.mm_to_inch(y), SuDoor.mm_to_inch(thickness))
      end
      points.each_cons(2) do |a, b|
        edge = group.entities.add_line(a, b)
        raise "门板 #{door['id']} 的开向线创建失败" unless edge&.valid?

        edge.layer = tag
      end
    end

    # ComponentDefinition#manifold? 从 SketchUp 2026.2 起可用。
    def solid?(group)
      definition = group.definition
      definition.respond_to?(:manifold?) ? definition.manifold? : group.manifold?
    end

    def write_attributes(group, door, params, batch)
      size = door.slice('w', 'h').merge('thickness' => params.fetch('door_thickness'))
      group.set_attribute(DICT, 'schema_version', SCHEMA_VERSION)
      group.set_attribute(DICT, 'batch_id', batch)
      group.set_attribute(DICT, 'door_id', "#{batch}/#{door.fetch('id')}")
      group.set_attribute(DICT, 'size_mm', JSON.generate(size))
      group.set_attribute(DICT, 'opening', door.fetch('opening'))
      group.set_attribute(DICT, 'basis', params.fetch('basis'))
      group.set_attribute(DICT, 'mount', params.fetch('mount'))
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

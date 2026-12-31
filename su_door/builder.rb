# frozen_string_literal: true

require 'json'
require 'time'
require_relative 'version'
require_relative 'pick_geometry'

module SuDoor
  # 在 SketchUp 模型中生成父组与板件子组（每块板为封闭实体子组），并写入 su-door 属性字典。
  # 局部坐标系：x 向右、y 向上、z 为外法线方向，原点位于画板区域左下角，单位毫米（建几何时换算为英寸）。
  module Builder
    DICT = 'su-door'
    DOOR_MATERIAL = 'su-door 门板'
    BOARD_MATERIAL = 'su-door 板件'
    DOOR_COLOR = [226, 208, 182].freeze
    BOARD_COLOR = [173, 149, 118].freeze
    OPENING_LABELS = { 'left' => '左开', 'right' => '右开', 'up' => '上开', 'down' => '下开' }.freeze
    KIND_LABELS = { 'divider' => '立板', 'shelf' => '层板' }.freeze

    module_function

    # 整个生成过程包在单步撤销操作中；失败时中止操作并抛出异常由调用方提示。
    # 在组/组件编辑上下文中，SketchUp 的 active_entities API 直接以世界坐标工作
    # （拾取、创建几何、设置变换都用世界坐标），关闭编辑上下文时由 SketchUp 自动换回局部坐标；
    # 因此这里统一按世界坐标设置父组变换即可，无需额外的上下文换算。
    def build(model, space, params, layout)
      unless layout[:ok]
        return { ok: false, error: (layout[:errors] || ['参数校验未通过']).join('；') }
      end

      cabinet = params['cabinet_name'].to_s.strip
      op_name = cabinet.empty? ? 'su-door：生成柜门与板件' : "su-door：生成#{cabinet}"
      model.start_operation(op_name, true)
      begin
        result = create_all(model, space, params, layout)
        model.commit_operation
      rescue StandardError
        model.abort_operation
        raise
      end

      model.selection.clear
      model.selection.add(result[:group])
      result
    end

    def create_all(model, space, params, layout)
      entities = model.active_entities
      parent = entities.add_group
      parent.name = cabinet_label(space, params)
      parent.transformation = world_transformation(space)
      parent.material = door_material(model)
      write_parent_attributes(parent, space, params, layout)

      door_mat = door_material(model)
      board_mat = board_material(model)

      totals = segment_totals(layout)
      doors = layout[:doors].map { |door| add_door(parent.entities, door, params, door_mat) }
      boards = layout[:boards].map { |board| add_board(parent.entities, board, params, totals, board_mat) }

      {
        ok: true,
        group: parent,
        name: parent.name,
        counts: {
          doors: doors.size,
          dividers: layout[:boards].count { |b| b[:kind] == 'divider' },
          shelves: layout[:boards].count { |b| b[:kind] == 'shelf' }
        }
      }
    end

    # 区域坐标系（x 向右、y 向上、z 外法线）到世界坐标的变换。
    def world_transformation(space)
      Geom::Transformation.axes(space[:origin], space[:u], space[:v], space[:n])
    end

    def cabinet_label(space, params)
      name = params['cabinet_name'].to_s.strip
      return name unless name.empty?

      "柜门 #{SuDoor.format_mm(space[:width_mm])}×#{SuDoor.format_mm(space[:height_mm])}"
    end

    def write_parent_attributes(parent, space, params, layout)
      parent.set_attribute(DICT, 'version', VERSION)
      parent.set_attribute(DICT, 'params', JSON.generate(params))
      parent.set_attribute(DICT, 'space', JSON.generate(space_meta(space)))
      parent.set_attribute(DICT, 'summary', JSON.generate(layout[:summary]))
      parent.set_attribute(DICT, 'generated_at', Time.now.strftime('%Y-%m-%d %H:%M:%S'))
    end

    def add_door(entities, door, params, material)
      group = add_box(entities, door[:x], door[:y], door[:z0], door[:w], door[:h], door[:z1] - door[:z0])
      group.name = "门板 #{door[:row] + 1}-#{door[:col] + 1} #{OPENING_LABELS[door[:opening]]}"
      apply_material(group, material, DICT, 'kind', 'door')
      group.set_attribute(DICT, 'version', VERSION)
      group.set_attribute(DICT, 'row', door[:row] + 1)
      group.set_attribute(DICT, 'col', door[:col] + 1)
      group.set_attribute(DICT, 'opening', door[:opening])
      group.set_attribute(DICT, 'opening_label', OPENING_LABELS[door[:opening]])
      group.set_attribute(DICT, 'size_mm', JSON.generate(
        'w' => SuDoor.round_mm(door[:w]), 'h' => SuDoor.round_mm(door[:h]),
        'thickness' => SuDoor.round_mm(door[:thickness]),
        'z0' => SuDoor.round_mm(door[:z0]), 'z1' => SuDoor.round_mm(door[:z1])
      ))
      group.set_attribute(DICT, 'edge_band', JSON.generate(params['edge_band_door']))
      group
    end

    def add_board(entities, board, params, totals, material)
      thickness = board[:z1] - board[:z0]
      group = add_box(entities, board[:x], board[:y], board[:z0], board[:w], board[:h], thickness)
      group.name = board_label(board, totals)
      apply_material(group, material, DICT, 'kind', board[:kind])
      group.set_attribute(DICT, 'version', VERSION)
      group.set_attribute(DICT, 'board_index', board[:index] + 1)
      group.set_attribute(DICT, 'segment', board[:segment] + 1)
      group.set_attribute(DICT, 'label', group.name)
      group.set_attribute(DICT, 'size_mm', JSON.generate(
        'w' => SuDoor.round_mm(board[:w]), 'h' => SuDoor.round_mm(board[:h]),
        'thickness' => SuDoor.round_mm(board[:thickness]), 'depth' => SuDoor.round_mm(board[:depth]),
        'z0' => SuDoor.round_mm(board[:z0]), 'z1' => SuDoor.round_mm(board[:z1])
      ))
      group.set_attribute(DICT, 'edge_band', JSON.generate(params['edge_band_board']))
      group
    end

    def segment_totals(layout)
      layout[:boards].each_with_object({}) do |board, acc|
        key = [board[:kind], board[:index]]
        acc[key] = (acc[key] || 0) + 1
      end
    end

    def board_label(board, totals)
      base = "#{KIND_LABELS[board[:kind]]} #{board[:index] + 1}"
      total = totals[[board[:kind], board[:index]]] || 1
      total > 1 ? "#{base} 段#{board[:segment] + 1}" : base
    end

    # 局部毫米坐标 → 子组实体，先建底面再 pushpull 成封闭实体。
    def add_box(entities, x, y, z, w, h, d)
      group = entities.add_group
      x0 = SuDoor.mm_to_inch(x)
      x1 = SuDoor.mm_to_inch(x + w)
      y0 = SuDoor.mm_to_inch(y)
      y1 = SuDoor.mm_to_inch(y + h)
      z0 = SuDoor.mm_to_inch(z)
      z1 = SuDoor.mm_to_inch(z + d)

      face = group.entities.add_face(
        Geom::Point3d.new(x0, y0, z0),
        Geom::Point3d.new(x1, y0, z0),
        Geom::Point3d.new(x1, y1, z0),
        Geom::Point3d.new(x0, y1, z0)
      )
      raise "无法创建 #{group.name} 的底面" unless face

      face.reverse! if face.normal.z.negative?
      face.pushpull(z1 - z0)
      unless group.definition.manifold?
        raise "生成的几何体不是封闭实体：x=#{x}, y=#{y}, z=#{z}, w=#{w}, h=#{h}, d=#{d}"
      end

      group
    end

    def apply_material(group, material, dict, kind_key, kind_value)
      group.material = material
      group.entities.grep(Sketchup::Face).each do |face|
        face.material = material
        face.back_material = material
      end
      group.set_attribute(dict, kind_key, kind_value)
    end

    def door_material(model)
      material = model.materials[DOOR_MATERIAL] || model.materials.add(DOOR_MATERIAL)
      material.color = Sketchup::Color.new(*DOOR_COLOR)
      material
    end

    def board_material(model)
      material = model.materials[BOARD_MATERIAL] || model.materials.add(BOARD_MATERIAL)
      material.color = Sketchup::Color.new(*BOARD_COLOR)
      material
    end

    def space_meta(space)
      {
        'mode' => space[:mode].to_s,
        'width_mm' => SuDoor.round_mm(space[:width_mm]),
        'height_mm' => SuDoor.round_mm(space[:height_mm]),
        'flipped' => !!space[:flipped],
        'origin_mm' => point_mm(space[:origin]),
        'u' => vector_components(space[:u]),
        'v' => vector_components(space[:v]),
        'n' => vector_components(space[:n]),
        'depth_forward_mm' => space[:depth_forward_mm],
        'depth_reverse_mm' => space[:depth_reverse_mm],
        'corners_mm' => PickGeometry.corners_of(space).map { |pt| point_mm(pt) }
      }
    end

    def point_mm(point)
      [SuDoor.round_mm(point.x * SuDoor::MM_PER_INCH, 3),
       SuDoor.round_mm(point.y * SuDoor::MM_PER_INCH, 3),
       SuDoor.round_mm(point.z * SuDoor::MM_PER_INCH, 3)]
    end

    def vector_components(vector)
      [vector.x.round(6), vector.y.round(6), vector.z.round(6)]
    end
  end
end

# frozen_string_literal: true

require_relative 'params'

module SuDoor
  module Opening
    module_function

    # 成品门左下角为原点。两端到铰链侧中点，面板和写入器只做坐标变换。
    def points(width, height, direction)
      case direction
      when 'left' then [[width, height], [0.0, height / 2.0], [width, 0.0]]
      when 'right' then [[0.0, height], [width, height / 2.0], [0.0, 0.0]]
      when 'up' then [[0.0, 0.0], [width / 2.0, height], [width, 0.0]]
      when 'down' then [[0.0, height], [width / 2.0, 0.0], [width, height]]
      else raise Rejected.new('choice', 'opening')
      end
    end

    def orient(door, direction)
      return door if door['opening'] == direction

      door.merge('opening' => direction, 'mark' => points(door['w'], door['h'], direction))
    end

    def selected(layout, ids)
      raise Rejected.new('selection', 'grid') unless ids.is_a?(Array)

      wanted = ids.to_h { |id| [id, true] }
      doors = layout.fetch('doors').select { |door| wanted.key?(door['id']) }
      raise Rejected.new('selection', 'grid') unless doors.size == wanted.size

      doors
    end

    # 规则网格按行、列输出，完整选区按实际位置排列，与点击顺序无关。
    def pair?(doors)
      return false unless doors.size == 2

      left, right = doors
      left['row'] == right['row'] && left['col'] + 1 == right['col'] &&
        left['y'] == right['y'] && left['h'] == right['h']
    end

    def apply(layout, ids, direction)
      targets = selected(layout, ids)
      raise Rejected.new('selection', 'grid') if targets.empty?

      if direction == 'pair'
        raise Rejected.new('pair', 'grid') unless pair?(targets)

        directions = { targets.first['id'] => 'left', targets.last['id'] => 'right' }
      else
        directions = targets.to_h { |door| [door['id'], direction] }
      end

      doors = layout['doors'].map do |door|
        value = directions[door['id']]
        value ? orient(door, value) : door
      end
      layout.merge('doors' => doors)
    end
  end
end

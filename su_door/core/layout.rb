# frozen_string_literal: true

require_relative 'opening'

module SuDoor
  # 局部原点在拾取区域左下角。x 向右、y 向上、z 向外，全部长度为 mm。
  module Layout
    EPS = 1e-7

    module_function

    def bounds(region, params)
      width = region.fetch('width_mm')
      height = region.fetch('height_mm')
      room = height - params['blank_top'] - params['blank_bottom']
      raise Rejected.new('blank', 'height', delta_mm: -room) unless room.positive?

      inset = params['mount'] == 'inset'
      extension = inset ? Params.sides(0.0) : params['extension']
      gap = params['gap']
      cover = Params::SIDES.to_h { |side| [side, extension[side] - gap[side]] }
      thickness = params['door_thickness']
      back = inset ? params['offset'] - thickness : params['offset']
      {
        'x' => -cover['left'], 'y' => params['blank_bottom'] - cover['bottom'],
        'w' => width + cover['left'] + cover['right'],
        'h' => room + cover['top'] + cover['bottom'],
        'z0' => back, 'z1' => back + thickness, 'cover' => cover
      }
    end

    def distribute(span, count, gap, previous, axis)
      net = span - (count - 1) * gap
      unless net.finite? && net.positive?
        raise Rejected.new('space', axis, delta_mm: net.finite? ? -net : nil)
      end

      return Array.new(count, net / count) unless previous && previous.size == count

      total = SuDoor.total(previous)
      return previous if total == net || (total - net).abs <= Float::EPSILON * net * count
      return Array.new(count, net / count) if previous.uniq.size == 1

      previous.map { |length| net * (length / total) }
    end

    # 定尺和影响预告共用同一移动边。末段贴外框时，改动左/上边。
    def neighbor_index(index, count)
      return nil if count == 1

      index == count - 1 ? index - 1 : index + 1
    end

    def resize(lengths, index, raw, axis)
      unless index.is_a?(Integer) && index.between?(0, lengths.size - 1) && lengths.size > 1
        raise Rejected.new('fixed', axis)
      end

      value = Params.number(raw, axis)
      neighbor = neighbor_index(index, lengths.size)
      remainder = lengths[neighbor] - (value - lengths[index])
      unless value.positive? && remainder.positive?
        target = value.positive? ? neighbor : index
        raise Rejected.new('space', axis, index: target, delta_mm: -[value, remainder].min)
      end

      result = lengths.dup
      result[index] = value
      result[neighbor] = remainder
      result
    end

    def compute(region, params, previous = nil, resize: nil)
      Params.validate!(params)
      box = bounds(region, params)
      cols = params['cols']
      rows = params['rows']
      vertical = params['vertical_gap']
      horizontal = params['horizontal_gap']
      if previous && (previous['widths'].size != cols || previous['heights'].size != rows)
        previous = nil
      end
      widths = distribute(box['w'], cols, vertical, previous&.fetch('widths'), 'col')
      heights = distribute(box['h'], rows, horizontal, previous&.fetch('heights'), 'row')
      if resize
        case resize['axis']
        when 'col' then widths = resize(widths, resize['index'], resize['value'], 'col')
        when 'row' then heights = resize(heights, resize['index'], resize['value'], 'row')
        else raise Rejected.new('field', 'axis')
        end
      end

      doors = []
      y = box['y'] + box['h']
      heights.each_with_index do |height, row|
        y -= height
        x = box['x']
        widths.each_with_index do |width, col|
          prior = previous && previous['doors'][doors.size]
          door = {
            'id' => "#{row + 1}-#{col + 1}", 'row' => row, 'col' => col,
            'x' => x, 'y' => y, 'w' => width, 'h' => height,
            'z0' => box['z0'], 'z1' => box['z1']
          }
          doors << Opening.orient(door, prior ? prior['opening'] : default_opening(col))
          x += width + vertical
        end
        y -= horizontal
      end

      layout = {
        'bounds' => box, 'widths' => widths, 'heights' => heights,
        'neighbors' => { 'col' => Array.new(cols) { |i| neighbor_index(i, cols) },
                         'row' => Array.new(rows) { |i| neighbor_index(i, rows) } },
        'doors' => doors, 'count' => doors.size
      }
      validate!(layout, params)
      layout
    end

    def default_opening(col)
      col.even? ? 'left' : 'right'
    end

    # 规则网格逐段核对端点、缝宽和外包。复核与排布使用同一份成品尺寸。
    def validate!(layout, params)
      doors = layout['doors']
      count = params['cols'] * params['rows']
      unless count.positive? && doors.size == count && layout['count'] == count &&
             layout['widths'].size == params['cols'] && layout['heights'].size == params['rows']
        raise Rejected.new('count', 'grid')
      end

      box = layout['bounds']
      y = box['y'] + box['h']
      layout['heights'].each_with_index do |height, row|
        y -= height
        x = box['x']
        layout['widths'].each_with_index do |width, col|
          door = doors[row * params['cols'] + col]
          unless width.positive? && height.positive? && door['z1'] > door['z0'] &&
                 Params::OPENINGS.include?(door['opening']) &&
                 door['mark'] == Opening.points(width, height, door['opening'])
            raise Rejected.new('door', door['id'])
          end

          expected = [x, y, width, height, box['z0'], box['z1']]
          actual = door.values_at('x', 'y', 'w', 'h', 'z0', 'z1')
          actual.zip(expected).each { |a, b| check_edge(a, b, door['id']) }
          x += width + params['vertical_gap']
        end
        check_edge(x - params['vertical_gap'], box['x'] + box['w'], 'col')
        y -= params['horizontal_gap']
      end
      check_edge(y + params['horizontal_gap'], box['y'], 'row')
    end

    def check_edge(actual, expected, target)
      delta = (actual - expected).abs
      return if delta <= EPS

      raise Rejected.new('closure', target, delta_mm: delta.finite? ? delta : nil)
    end
  end
end

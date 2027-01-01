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
      unless [width, height].all? { |size| size.is_a?(Numeric) && size.finite? && size.positive? }
        raise Rejected.new('space', 'region')
      end
      room = height - params['blank_top'] - params['blank_bottom']
      raise Rejected.new('non_finite', 'height') unless room.finite?
      raise Rejected.new('blank', 'height', delta_mm: -room) unless room.positive?

      extension = params['extension']
      gap = params['gap']
      cover = Params::SIDES.to_h { |side| [side, extension[side] - gap[side]] }
      thickness = params['door_thickness']
      back = params['offset']
      box = {
        'x' => -cover['left'], 'y' => params['blank_bottom'] - cover['bottom'],
        'w' => width + cover['left'] + cover['right'],
        'h' => room + cover['top'] + cover['bottom'],
        'z0' => back, 'z1' => back + thickness, 'cover' => cover
      }
      unless box.values_at('x', 'y', 'w', 'h', 'z0', 'z1').all?(&:finite?)
        raise Rejected.new('non_finite', 'bounds')
      end
      box
    end

    # 只移动紧贴末端的连续锁。来源索引同时用于继承开向，避免跨行串位。
    def sources(locks, count, axis)
      old_count = locks.size
      return Array.new(count) { |i| i } if count == old_count

      tail = old_count
      tail -= 1 while tail.positive? && locks[tail - 1]
      start = count - (old_count - tail)
      if start.negative? || locks[start...tail].to_a.any?
        raise Rejected.new('locked', axis, locks: locks.each_index.select { |i| locks[i] })
      end

      Array.new(count) do |i|
        if i >= start
          tail + i - start
        elsif i < tail
          i
        end
      end
    end

    def distribute(net, previous, locks, source, axis)
      fixed = source.each_index.select { |i| locks[i] }
      raise Rejected.new('non_finite', axis) unless net.finite?

      same_count = previous.size == source.size
      if same_count && net.positive? && (SuDoor.total(previous) - net).abs <= Float::EPSILON * net * source.size
        return previous.dup
      end

      free_count = source.size - fixed.size
      remaining = net - SuDoor.total(fixed.map { |i| previous[source[i]] })
      if free_count.zero? || !remaining.positive?
        raise Rejected.new('space', axis, locks: fixed, delta_mm: remaining.abs)
      end

      # 仅外包改变时保留手动比例，行列重排时均分未锁部分。
      if same_count
        free = previous.reject.with_index { |_, i| locks[i] }
        total = SuDoor.total(free) if free.uniq.size > 1
      end
      source.each_with_index.map do |old, i|
        if locks[i]
          previous[old]
        elsif total
          remaining * (previous[old] / total)
        else
          remaining / free_count.to_f
        end
      end
    end

    def neighbors(index, locks)
      [index + 1, index - 1].select { |i| i.between?(0, locks.size - 1) }
    end

    def resize!(lengths, locks, index, raw, axis)
      value = Params.number(raw, axis)
      delta = value - lengths[index]
      raise Rejected.new('space', axis, index: index, delta_mm: -value) unless value.positive?
      raise Rejected.new('locked', axis, index: index, locks: [index], delta_mm: delta.abs) if locks[index]
      return if delta.zero?

      blocked, available = neighbors(index, locks).partition { |i| locks[i] }
      neighbor = available.find { |i| lengths[i] > delta }
      unless neighbor
        shortage = available.empty? ? delta.abs : delta - lengths.values_at(*available).max
        raise Rejected.new('space', axis, index: index, locks: blocked, delta_mm: shortage)
      end
      lengths[neighbor] -= delta
      lengths[index] = value
    end

    def selection_ranges(previous, ids)
      return {} if ids == []
      unless previous && ids.is_a?(Array) && ids.size >= 2 && ids.uniq.size == ids.size
        raise Rejected.new('selection', 'doors')
      end

      by_id = previous['doors'].to_h { |door| [door['id'], door] }
      doors = ids.map { |id| by_id.fetch(id) { raise Rejected.new('selection', 'doors') } }
      %w[col row].each do |axis|
        other = axis == 'col' ? 'row' : 'col'
        next unless doors.map { |door| door[other] }.uniq.one?

        indices = doors.map { |door| door[axis] }.sort
        return { axis => indices, other => [] } if indices.last - indices.first + 1 == indices.size
      end
      raise Rejected.new('selection', 'doors')
    end

    def axis_plan(axis, net, count, previous, edit, ranges)
      lengths = previous ? previous[axis == 'col' ? 'widths' : 'heights'] : []
      old_locks = previous&.dig('locks', axis) || Array.new(lengths.size, false)
      source = sources(old_locks, count, axis)
      locks = source.map { |old| old.nil? ? false : old_locks[old] }
      sizes = distribute(net, lengths, locks, source, axis)
      if edit && edit['axis'] == axis
        index = edit['index']
        raise Rejected.new('field', axis) unless index.is_a?(Integer) && index.between?(0, count - 1)

        if edit['type'] == 'lock'
          value = edit.fetch('value', !locks[index])
          raise Rejected.new('choice', axis) unless [true, false].include?(value)

          locks[index] = value
        else
          resize!(sizes, locks, index, edit['value'], axis)
        end
      end
      if ranges
        indices = ranges.fetch(axis) { sizes.each_index.to_a }.reject { |i| locks[i] }
        if indices.size > 1
          mean = SuDoor.total(sizes.values_at(*indices)) / indices.size.to_f
          indices.each { |i| sizes[i] = mean }
        end
      end
      [sizes, locks, source]
    end

    def compute(region, params, previous = nil, resize: nil, lock: nil, equalize: nil)
      params = Params.normalize(params)
      box = bounds(region, params)
      cols = params['cols']
      rows = params['rows']
      vertical = params['vertical_gap']
      horizontal = params['horizontal_gap']
      edit = lock ? lock.merge('type' => 'lock') : resize
      raise Rejected.new('field', 'axis') if edit && !%w[col row].include?(edit['axis'])

      ranges = selection_ranges(previous, equalize) unless equalize.nil?
      net_width = box['w'] - (cols - 1) * vertical
      net_height = box['h'] - (rows - 1) * horizontal
      widths, col_locks, col_source = axis_plan('col', net_width, cols, previous, edit, ranges)
      heights, row_locks, row_source = axis_plan('row', net_height, rows, previous, edit, ranges)

      doors = []
      y = box['y'] + box['h']
      heights.each_with_index do |height, row|
        y -= height
        x = box['x']
        old_row = row_source[row]
        widths.each_with_index do |width, col|
          old_col = col_source[col]
          prior = previous['doors'][old_row * previous['widths'].size + old_col] if old_row && old_col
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
        'locks' => { 'col' => col_locks, 'row' => row_locks },
        'neighbors' => { 'col' => preferred_neighbors(col_locks), 'row' => preferred_neighbors(row_locks) },
        'doors' => doors, 'count' => doors.size
      }
      validate!(layout, params)
      layout
    end

    def preferred_neighbors(locks)
      locks.each_index.map { |i| neighbors(i, locks).find { |j| !locks[j] } unless locks[i] }
    end

    def default_opening(col)
      col.even? ? 'left' : 'right'
    end

    # 从当前有效布局即时导出，开向编辑后无需同步第二份门扇状态。
    def export(region, params, layout)
      params = Params.normalize(params)
      validate!(layout, params)
      gap = params['gap']
      doors = layout['doors'].map do |door|
        {
          'label' => door['id'], 'row' => door['row'], 'col' => door['col'],
          'w_mm' => door['w'], 'h_mm' => door['h'], 'swing' => door['opening'],
          'marks_tag' => 'su-door 开向线'
        }
      end
      {
        'schema' => 'su-door/output/v1', 'pick_tool' => region['mode'],
        'picked_rect_mm' => { 'w' => region['width_mm'], 'h' => region['height_mm'] },
        'cols' => params['cols'], 'rows' => params['rows'],
        'top_clearance_mm' => params['blank_top'], 'bottom_clearance_mm' => params['blank_bottom'],
        'thickness_mm' => params['door_thickness'], 'offset_mm' => params['offset'],
        'ext_mm' => short_sides(params['extension']),
        'gap_mm' => short_sides(gap).merge('h' => params['horizontal_gap'], 'v' => params['vertical_gap']),
        'door_count' => doors.size, 'mark_line_count' => SuDoor.total(layout['doors'].map { |d| d['mark'].size - 1 }),
        'doors' => doors
      }
    end

    def short_sides(values)
      Params::SIDES.to_h { |side| [side[0], values[side]] }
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

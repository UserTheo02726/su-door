# frozen_string_literal: true

require_relative 'version'

module SuDoor
  # 门板、立板、层板的尺寸与位置计算（纯计算，单位毫米，不依赖 SketchUp 模型）。
  # 局部坐标系：x 向右、y 向上、z 垂直画板区域向外（柜外为正），原点在画板区域左下角。
  module Layout
    EPS = 0.01

    module_function

    def compute(space, params)
      errors = []
      warnings = []

      space_w = space[:width_mm].to_f
      space_h = space[:height_mm].to_f
      cols = params['cols'].to_i
      rows = params['rows'].to_i
      widths = Array(params['col_widths']).map(&:to_f)
      heights = Array(params['row_heights']).map(&:to_f)
      openings = params['openings']
      blank_top = params['blank_top'].to_f
      blank_bottom = params['blank_bottom'].to_f
      overlay = params['mount'] == 'overlay'
      thickness = params['door_thickness'].to_f
      inset_depth = params['inset_depth'].to_f
      depth = params['depth'].to_f
      divider_t = params['divider_thickness'].to_f
      divider_d = params['divider_depth'].to_f
      gap = params['gap']
      extension = params['extension']

      auto_dividers = Array.new([cols - 1, 0].max) do |i|
        rows.times.any? { |r| openings[r][i] == 'right' || openings[r][i + 1] == 'left' }
      end
      auto_shelves = Array.new([rows - 1, 0].max) do |j|
        cols.times.any? { |c| openings[j][c] == 'down' || openings[j + 1][c] == 'up' }
      end
      divider_manual = Array(params['divider_manual'])
      shelf_manual = Array(params['shelf_manual'])
      active_dividers = auto_dividers.each_with_index.map { |a, i| a || divider_manual[i] == true }
      active_shelves = auto_shelves.each_with_index.map { |a, j| a || shelf_manual[j] == true }
      priority = openings.flatten.all? { |o| o == 'up' || o == 'down' } ? 'shelf' : 'divider'
      any_boards = active_dividers.any? || active_shelves.any?

      region_h = space_h - blank_top - blank_bottom

      summary = {
        space_w: space_w,
        space_h: space_h,
        cols: cols,
        rows: rows,
        blank_top: blank_top,
        blank_bottom: blank_bottom,
        region_h: region_h,
        mount: params['mount'],
        overlay: overlay,
        inset_depth: inset_depth,
        door_thickness: thickness,
        depth: depth,
        divider_thickness: divider_t,
        divider_depth: divider_d,
        priority: priority,
        auto_dividers: auto_dividers,
        auto_shelves: auto_shelves,
        active_dividers: active_dividers,
        active_shelves: active_shelves,
        door_total_w: 0.0,
        door_total_h: 0.0,
        door_widths: [],
        door_heights: [],
        door_z0: overlay ? 0.0 : -inset_depth,
        door_z1: (overlay ? 0.0 : -inset_depth) + thickness,
        board_front_z1: overlay ? 0.0 : -inset_depth,
        board_back_z0: (overlay ? 0.0 : -inset_depth) - divider_d,
        counts: { doors: 0, dividers: 0, shelves: 0 }
      }

      # ---- 参数合法性校验 ----
      errors << '画板区域宽度无效' unless space_w > EPS
      errors << '画板区域高度无效' unless space_h > EPS
      errors << '上留空不能为负数' if blank_top.negative?
      errors << '下留空不能为负数' if blank_bottom.negative?
      errors << '上留空与下留空之和必须小于画板区域总高' if region_h <= EPS
      errors << '门板厚度必须大于 0' unless thickness > EPS
      errors << '内嵌深度不能为负数' if !overlay && inset_depth.negative?
      errors << '总深必须大于 0' unless depth > EPS

      unless widths.size == cols && widths.all? { |v| v.positive? }
        errors << '列宽数据无效'
      end
      unless heights.size == rows && heights.all? { |v| v.positive? }
        errors << '行高数据无效'
      end

      %w[top right bottom left].each do |dir|
        errors << '预留间隙不能为负数' if gap[dir].to_f.negative?
      end
      if overlay
        %w[top right bottom left].each do |dir|
          errors << '盖板延伸不能为负数' if extension[dir].to_f.negative?
        end
      end
      if any_boards
        errors << '立板厚度必须大于 0' unless divider_t > EPS
        errors << '立板深度必须大于 0' unless divider_d > EPS
      end

      if errors.any?
        return error_result(errors, warnings, summary)
      end

      # ---- 门板总尺寸与排布 ----
      grid_h = SuDoor.total(heights)
      ext = if overlay
              {
                'top' => extension['top'].to_f, 'right' => extension['right'].to_f,
                'bottom' => extension['bottom'].to_f, 'left' => extension['left'].to_f
              }
            else
              { 'top' => 0.0, 'right' => 0.0, 'bottom' => 0.0, 'left' => 0.0 }
            end
      g = {
        'top' => gap['top'].to_f, 'right' => gap['right'].to_f,
        'bottom' => gap['bottom'].to_f, 'left' => gap['left'].to_f
      }
      g_inner_v = (g['left'] + g['right']) / 2.0
      g_inner_h = (g['top'] + g['bottom']) / 2.0
      total_gap_v = g['left'] + g['right'] + (cols - 1) * g_inner_v
      total_gap_h = g['top'] + g['bottom'] + (rows - 1) * g_inner_h

      door_total_w = space_w + ext['left'] + ext['right'] - total_gap_v
      door_total_h = grid_h + ext['top'] + ext['bottom'] - total_gap_h

      errors << '门板总宽不足：预留间隙或列数过大，请调整参数' if door_total_w <= EPS
      errors << '门板总高不足：预留间隙、留空或行数过大，请调整参数' if door_total_h <= EPS

      if errors.any?
        return error_result(errors, warnings, summary)
      end

      sum_w = SuDoor.total(widths)
      sum_h = SuDoor.total(heights)
      door_widths = widths.map { |w| door_total_w * w / sum_w }
      door_heights = heights.map { |h| door_total_h * h / sum_h }

      if door_widths.any? { |v| v <= EPS }
        errors << '存在宽度过小的门板：请减少列数或调整列宽与预留间隙'
      end
      if door_heights.any? { |v| v <= EPS }
        errors << '存在高度过小的门板：请减少行数或调整行高与预留间隙'
      end
      if errors.any?
        return error_result(errors, warnings, summary)
      end

      # 横向：从左到右依次排布，外盖门板超出画板区域，内嵌门板位于区域内。
      x_start = (overlay ? -ext['left'] : 0.0) + g['left']
      x_ranges = []
      cursor_x = x_start
      cols.times do |c|
        x_ranges << [cursor_x, cursor_x + door_widths[c]]
        cursor_x += door_widths[c] + g_inner_v
      end

      # 纵向：行索引 0 为最上一行，从下往上排布。
      y_start = blank_bottom + (overlay ? -ext['bottom'] : 0.0) + g['bottom']
      row_y = Array.new(rows)
      cursor_y = y_start
      (rows - 1).downto(0) do |r|
        row_y[r] = [cursor_y, cursor_y + door_heights[r]]
        cursor_y += door_heights[r] + g_inner_h
      end

      door_z0 = overlay ? 0.0 : -inset_depth
      door_z1 = door_z0 + thickness
      doors = []
      rows.times do |r|
        cols.times do |c|
          doors << {
            row: r,
            col: c,
            x: x_ranges[c][0],
            y: row_y[r][0],
            w: door_widths[c],
            h: door_heights[r],
            z0: door_z0,
            z1: door_z1,
            opening: openings[r][c],
            thickness: thickness
          }
        end
      end

      # ---- 分格线与板件 ----
      col_bounds = [0.0]
      widths.each { |w| col_bounds << col_bounds[-1] + w }

      grid_y0 = blank_bottom
      grid_y1 = blank_bottom + grid_h
      row_space_y0 = Array.new(rows)
      row_space_y1 = Array.new(rows)
      cursor = grid_y1
      rows.times do |r|
        row_space_y1[r] = cursor
        cursor -= heights[r]
        row_space_y0[r] = cursor
      end
      # 行分界线下标 j 对应“第 j 行与第 j+1 行之间”，顺序从上到下。
      row_boundaries = (0...(rows - 1)).map { |j| row_space_y0[j] }
      col_boundaries = (0...(cols - 1)).map { |i| col_bounds[i + 1] }

      board_z1 = overlay ? 0.0 : -inset_depth
      board_z0 = board_z1 - divider_d

      boards = []
      half_t = divider_t / 2.0

      if priority == 'divider'
        # 立板贯穿整个区域；层板在立板处被截断。
        active_dividers.each_with_index do |on, i|
          next unless on

          xc = col_boundaries[i]
          boards << {
            kind: 'divider', index: i, segment: 0,
            x: xc - half_t, y: grid_y0, w: divider_t, h: grid_h,
            z0: board_z0, z1: board_z1, thickness: divider_t, depth: divider_d
          }
        end
        bands = active_dividers.each_with_index.filter_map do |on, i|
          next unless on

          xc = col_boundaries[i]
          [xc - half_t, xc + half_t]
        end
        x_segments = complement(0.0, space_w, bands)
        active_shelves.each_with_index do |on, j|
          next unless on

          yc = row_boundaries[j]
          x_segments.each_with_index do |(x0, x1), k|
            boards << {
              kind: 'shelf', index: j, segment: k,
              x: x0, y: yc - half_t, w: x1 - x0, h: divider_t,
              z0: board_z0, z1: board_z1, thickness: divider_t, depth: divider_d
            }
          end
        end
      else
        # 层板贯穿整个区域；立板在层板处被截断。
        active_shelves.each_with_index do |on, j|
          next unless on

          yc = row_boundaries[j]
          boards << {
            kind: 'shelf', index: j, segment: 0,
            x: 0.0, y: yc - half_t, w: space_w, h: divider_t,
            z0: board_z0, z1: board_z1, thickness: divider_t, depth: divider_d
          }
        end
        bands = active_shelves.each_with_index.filter_map do |on, j|
          next unless on

          yc = row_boundaries[j]
          [yc - half_t, yc + half_t]
        end
        y_segments = complement(grid_y0, grid_y1, bands)
        active_dividers.each_with_index do |on, i|
          next unless on

          xc = col_boundaries[i]
          y_segments.each_with_index do |(y0, y1), k|
            boards << {
              kind: 'divider', index: i, segment: k,
              x: xc - half_t, y: y0, w: divider_t, h: y1 - y0,
              z0: board_z0, z1: board_z1, thickness: divider_t, depth: divider_d
            }
          end
        end
      end

      summary[:region_h] = grid_h
      summary[:door_total_w] = door_total_w
      summary[:door_total_h] = door_total_h
      summary[:door_widths] = door_widths
      summary[:door_heights] = door_heights
      summary[:door_z0] = door_z0
      summary[:door_z1] = door_z1
      summary[:board_front_z1] = board_z1
      summary[:board_back_z0] = board_z0
      summary[:counts] = {
        doors: doors.size,
        dividers: boards.count { |b| b[:kind] == 'divider' },
        shelves: boards.count { |b| b[:kind] == 'shelf' }
      }

      {
        ok: true,
        errors: errors,
        warnings: warnings,
        summary: summary,
        grid: {
          col_bounds: col_bounds,
          col_boundaries: col_boundaries,
          row_boundaries: row_boundaries,
          widths: widths,
          heights: heights,
          region: { x0: 0.0, y0: grid_y0, x1: space_w, y1: grid_y1 }
        },
        doors: doors,
        boards: boards
      }
    end

    def error_result(errors, warnings, summary)
      {
        ok: false,
        errors: errors,
        warnings: warnings,
        summary: summary,
        grid: nil,
        doors: [],
        boards: []
      }
    end

    # 从 [min, max] 中挖去若干区间，返回剩余区间（忽略长度不足 EPS 的碎段）。
    def complement(min_val, max_val, cuts)
      cursor = min_val
      segments = []
      cuts.sort_by { |a, _| a }.each do |a, b|
        segments << [cursor, a] if a - cursor > EPS
        cursor = [cursor, b].max
      end
      segments << [cursor, max_val] if max_val - cursor > EPS
      segments
    end
  end
end

# frozen_string_literal: true

require_relative 'version'

module SuDoor
  # 参数模型：默认值、归一化、校验辅助与配置序列化。
  # 所有尺寸均为毫米，参数键统一使用字符串，便于与 HTML 面板直接交换 JSON。
  module Params
    MAX_GRID = 9
    MOUNTS = %w[overlay inset].freeze
    OPENINGS = %w[left right up down].freeze
    DIRECTIONS = %w[top right bottom left].freeze
    DEFAULT_DEPTH = 550.0

    PREF_KEYS = %w[
      cols rows blank_top blank_bottom mount inset_depth extension gap
      door_thickness divider_thickness divider_depth smart_depth
      edge_band_door edge_band_board
    ].freeze

    DEFAULTS = {
      'cabinet_name' => '',
      'cols' => 1,
      'rows' => 1,
      'blank_top' => 0.0,
      'blank_bottom' => 0.0,
      'mount' => 'overlay',
      'inset_depth' => 18.0,
      'extension' => { 'top' => 18.0, 'right' => 18.0, 'bottom' => 18.0, 'left' => 18.0 }.freeze,
      'gap' => { 'top' => 2.0, 'right' => 2.0, 'bottom' => 2.0, 'left' => 2.0 }.freeze,
      'door_thickness' => 18.0,
      'divider_thickness' => 18.0,
      'divider_depth' => DEFAULT_DEPTH,
      'smart_depth' => true,
      'edge_band_door' => { 'top' => 1.0, 'right' => 1.0, 'bottom' => 1.0, 'left' => 1.0 }.freeze,
      'edge_band_board' => { 'top' => 1.0, 'right' => 1.0, 'bottom' => 1.0, 'left' => 1.0 }.freeze
    }.freeze

    module_function

    # 根据门板区域与配置偏好构建一份完整的初始参数。
    def build(space, prefs: nil, cabinet_name: nil, flip_normal: false, depth: nil)
      merged = merge_prefs(DEFAULTS, prefs)
      base_depth = (depth || default_depth(space, flip_normal)).to_f

      raw = {}
      PREF_KEYS.each { |key| raw[key] = merged[key] }
      raw['cabinet_name'] = default_cabinet_name(space, merged, cabinet_name)
      raw['flip_normal'] = !!flip_normal
      raw['depth'] = base_depth
      raw['col_widths'] = equal_split(space[:width_mm].to_f, clamp_int(merged['cols'], 1, MAX_GRID))
      blank_top = numeric(merged['blank_top'], 0.0)
      blank_bottom = numeric(merged['blank_bottom'], 0.0)
      target = space[:height_mm].to_f - blank_top - blank_bottom
      rows = clamp_int(merged['rows'], 1, MAX_GRID)
      raw['row_heights'] = target.positive? ? equal_split(target, rows) : Array.new(rows, 0.0)
      raw['openings'] = default_openings(clamp_int(merged['cols'], 1, MAX_GRID), rows)
      raw['divider_manual'] = Array.new([clamp_int(merged['cols'], 1, MAX_GRID) - 1, 0].max, false)
      raw['shelf_manual'] = Array.new([rows - 1, 0].max, false)

      normalize(raw, space)
    end

    # 将任意来源的参数整理为结构完整的参数哈希。
    # 结构性字段（列宽/行高之和、数组长度）会被修正；数值范围是否合法交由 Layout 校验并报告。
    def normalize(raw, space)
      raw = {} unless raw.is_a?(Hash)
      p = {}
      space_w = space[:width_mm].to_f
      space_h = space[:height_mm].to_f

      cols = clamp_int(raw['cols'], 1, MAX_GRID)
      rows = clamp_int(raw['rows'], 1, MAX_GRID)
      p['cols'] = cols
      p['rows'] = rows

      p['blank_top'] = numeric(raw['blank_top'], DEFAULTS['blank_top'])
      p['blank_bottom'] = numeric(raw['blank_bottom'], DEFAULTS['blank_bottom'])
      p['mount'] = MOUNTS.include?(raw['mount']) ? raw['mount'] : DEFAULTS['mount']
      p['inset_depth'] = numeric(raw['inset_depth'], DEFAULTS['inset_depth'])
      p['door_thickness'] = numeric(raw['door_thickness'], DEFAULTS['door_thickness'])
      p['divider_thickness'] = numeric(raw['divider_thickness'], DEFAULTS['divider_thickness'])
      p['smart_depth'] = boolean(raw['smart_depth'], DEFAULTS['smart_depth'])
      p['flip_normal'] = boolean(raw['flip_normal'], false)

      p['extension'] = normalize_dirs(raw['extension'], DEFAULTS['extension'])
      p['gap'] = normalize_dirs(raw['gap'], DEFAULTS['gap'])
      p['edge_band_door'] = normalize_dirs(raw['edge_band_door'], DEFAULTS['edge_band_door'])
      p['edge_band_board'] = normalize_dirs(raw['edge_band_board'], DEFAULTS['edge_band_board'])

      p['depth'] = numeric(raw['depth'], default_depth(space, p['flip_normal']))
      smart = p['smart_depth']
      p['divider_depth'] = smart ? p['depth'] : numeric(raw['divider_depth'], p['depth'])

      p['cabinet_name'] = raw['cabinet_name'].to_s.strip[0, 40]

      # 列宽之和必须等于区域宽度，行高之和必须等于扣除留空后的净高。
      p['col_widths'] = normalize_lengths(raw['col_widths'], cols, space_w)
      target_h = space_h - p['blank_top'] - p['blank_bottom']
      p['row_heights'] =
        if target_h.positive?
          normalize_lengths(raw['row_heights'], rows, target_h)
        else
          Array.new(rows, 0.0)
        end

      p['openings'] = normalize_openings(raw['openings'], cols, rows)
      p['divider_manual'] = normalize_bools(raw['divider_manual'], [cols - 1, 0].max)
      p['shelf_manual'] = normalize_bools(raw['shelf_manual'], [rows - 1, 0].max)

      p
    end

    # 柜体名称优先级：显式参数 > 区域附带的名称（如所选几何体所在组名）> 记忆的偏好名称。
    def default_cabinet_name(space, merged, explicit)
      return explicit.to_s unless explicit.nil?

      from_space = space[:cabinet_name].to_s.strip
      return from_space unless from_space.empty?

      merged['cabinet_name'].to_s
    end

    # 只保留可复用的界面配置项，用于命名配置与“上次参数”记忆。
    def preferences(params)
      prefs = {}
      PREF_KEYS.each do |key|
        value = params[key]
        prefs[key] = value.is_a?(Hash) ? value.dup : value
      end
      prefs
    end

    def default_openings(cols, rows)
      Array.new(rows) do
        Array.new(cols) { |col| col.even? ? 'left' : 'right' }
      end
    end

    def default_depth(space, flip_normal)
      detected = flip_normal ? space[:depth_reverse_mm] : space[:depth_forward_mm]
      detected && detected.to_f.positive? ? detected.to_f : DEFAULT_DEPTH
    end

    def merge_prefs(base, override)
      result = {}
      base.each { |key, value| result[key] = value.is_a?(Hash) ? value.dup : value }
      return result unless override.is_a?(Hash)

      override.each do |key, value|
        key = key.to_s
        next unless result.key?(key)

        if result[key].is_a?(Hash) && value.is_a?(Hash)
          result[key] = result[key].merge(value.transform_keys(&:to_s))
        else
          result[key] = value
        end
      end
      result
    end

    def normalize_dirs(value, defaults)
      value = {} unless value.is_a?(Hash)
      DIRECTIONS.each_with_object({}) do |dir, out|
        out[dir] = numeric(value[dir] || value[dir.to_sym], defaults[dir])
      end
    end

    # 调整某一列宽/行高，使其尽量等于 new_value，其余项按原比例分配剩余总量。
    # 每项至少保留 min_value 毫米；输入无效或总数无法容纳时返回 nil。
    def redistribute_length(values, index, new_value, total, min_value: 1.0)
      arr = Array(values).map(&:to_f)
      count = arr.size
      total = total.to_f
      return nil if index.nil? || index.to_i != index || index.to_i.negative? || index.to_i >= count
      return nil unless total.positive?

      idx = index.to_i
      return [total] if count == 1

      value = numeric(new_value, nil)
      return nil if value.nil?

      max_value = total - min_value * (count - 1)
      return nil if max_value < min_value

      target = value.clamp(min_value, max_value)
      # 显式逐个收集其余项：不同 Ruby 实现里 Enumerator#reject 的返回值形态不一致，
      # 直接依赖它再 map(&:to_f) 会把 [值, 索引] 数组带进后续计算。
      others = []
      arr.each_with_index { |v, i| others << v.to_f unless i == idx }
      remaining = total - target
      # 其余项原本都为正时按原比例分配；否则等分。分配后仍保证每项不低于下限。
      weights = others.all?(&:positive?) ? others : Array.new(others.size, 1.0)
      new_others = allocate_with_minimums(weights, remaining, min_value)
      return nil if new_others.nil?

      out = Array.new(count, 0.0)
      out[idx] = target
      k = 0
      count.times do |i|
        next if i == idx

        out[i] = new_others[k]
        k += 1
      end
      out
    end

    # 按权重把 amount 分给各项，并保证每项不低于 min_value；无法满足时返回 nil。
    # 若按权重直接分配会让某些项低于下限，则把低于下限的项固定为 min_value，
    # 剩余额度继续在其余项中按权重分配，避免“按比例”结果突破下限。
    def allocate_with_minimums(weights, amount, min_value)
      count = weights.size
      return [] if count.zero?
      return nil if amount < min_value * count - 1e-9

      values = Array.new(count, 0.0)
      active = (0...count).to_a
      budget = amount.to_f
      loop do
        if active.size == 1
          i = active.first
          values[i] = budget
          break
        end
        weight_sum = SuDoor.total(active.map { |i| weights[i] })
        shares = active.map { |i| weights[i] * budget / weight_sum }
        below = shares.each_index.select { |k| shares[k] < min_value - 1e-9 }
        if below.empty?
          active.each_with_index { |i, k| values[i] = shares[k] }
          # 消除浮点累加误差，让所有项之和严格等于 amount。
          last = active.last
          values[last] = budget - SuDoor.total(active[0...-1].map { |i| values[i] })
          break
        end
        # 先把低于下限的项固定为 min_value，再从待分配额度与权重中移除。
        below.each do |k|
          i = active[k]
          values[i] = min_value
          budget -= min_value
        end
        active -= below.map { |k| active[k] }
        next unless active.empty?

        return nil if budget > 1e-6

        break
      end
      values
    end

    def normalize_lengths(values, count, total)
      values = Array(values)
      numbers = values.first(count).map { |v| numeric(v, nil) }
      valid = numbers.size == count && numbers.all? { |v| v && v.positive? }
      if valid && total.positive?
        sum = SuDoor.total(numbers)
        scaled = numbers.map { |v| v * total / sum }
        # 消除浮点累加误差，让最后一列严格补齐。
        scaled[-1] = total - SuDoor.total(scaled[0...-1])
        scaled
      elsif total.positive?
        equal_split(total, count)
      else
        Array.new(count, 0.0)
      end
    end

    def normalize_openings(raw, cols, rows)
      defaults = default_openings(cols, rows)
      raw = [] unless raw.is_a?(Array)
      Array.new(rows) do |row|
        source_row = raw[row].is_a?(Array) ? raw[row] : []
        Array.new(cols) do |col|
          value = source_row[col]
          OPENINGS.include?(value) ? value : defaults[row][col]
        end
      end
    end

    def normalize_bools(raw, count)
      raw = [] unless raw.is_a?(Array)
      Array.new(count) { |i| boolean(raw[i], false) }
    end

    def equal_split(total, count)
      base = total.to_f / count
      values = Array.new(count, base)
      values[-1] = total.to_f - base * (count - 1) if count.positive?
      values
    end

    def clamp_int(value, min, max)
      int =
        if value.is_a?(Numeric)
          value.to_i
        else
          Integer(value.to_s.strip, 10)
        end
      [[int, min].max, max].min
    rescue ArgumentError, TypeError
      min
    end

    def numeric(value, fallback)
      return fallback if value.nil? || value == ''

      number = value.is_a?(Numeric) ? value.to_f : Float(value.to_s.strip)
      number.finite? ? number : fallback
    rescue ArgumentError, TypeError
      fallback
    end

    def boolean(value, fallback = false)
      case value
      when true, 1 then true
      when false, 0 then false
      when String
        return true if %w[true 1 yes on].include?(value.strip.downcase)
        return false if %w[false 0 no off].include?(value.strip.downcase)

        fallback
      else
        fallback
      end
    end
  end
end

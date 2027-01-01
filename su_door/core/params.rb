# frozen_string_literal: true

require_relative '../version'

module SuDoor
  # 校验失败只携带结构化事实，由视图决定提示方式。
  class Rejected < StandardError
    attr_reader :details

    def initialize(code, target, **facts)
      @details = { 'code' => code, 'target' => target }.merge(facts.transform_keys(&:to_s))
      super(code)
    end
  end

  module Params
    MAX_CELLS = 10_000
    OPENING_EXTENSION = 18.0
    DECIMAL = /\A[+-]?(?:\d+(?:\.\d*)?|\.\d+)(?:[Ee][+-]?\d+)?\z/
    SIDES = %w[top right bottom left].freeze
    OPENINGS = %w[left right up down].freeze
    BASES = %w[outer opening].freeze
    MOUNTS = %w[overlay inset].freeze
    LINKS = %w[extension_linked gap_linked gap_split].freeze
    CONFIG_KEYS = (%w[basis mount door_thickness offset extension gap vertical_gap horizontal_gap] + LINKS).freeze
    LENGTHS = %w[blank_top blank_bottom door_thickness offset vertical_gap horizontal_gap].freeze

    module_function

    def sides(value)
      SIDES.to_h { |side| [side, value] }
    end

    def defaults
      {
        'cols' => 2, 'rows' => 1, 'blank_top' => 0.0, 'blank_bottom' => 0.0,
        'basis' => 'outer', 'mount' => 'overlay', 'door_thickness' => 18.0, 'offset' => 0.0,
        'extension' => sides(0.0), 'gap' => sides(2.0),
        'vertical_gap' => 2.0, 'horizontal_gap' => 2.0,
        'extension_linked' => true, 'gap_linked' => true, 'gap_split' => false
      }
    end

    def number(value, field)
      unless value.is_a?(Numeric) || (value.is_a?(String) && value.strip.match?(DECIMAL))
        raise Rejected.new('number', field)
      end

      result = Float(value, exception: false)
      raise Rejected.new('number', field) unless result&.finite?

      result
    end

    # 只联动用户主动提交的边。读取配置和重新勾选联动都保留已有差异。
    def edit(params, intent)
      field = intent['field']
      raw = intent['value']
      if %w[cols rows].include?(field) && [-1, 1].include?(intent['step'])
        raw = params[field] + intent['step']
      end
      if field == 'inner_gap'
        value = number(raw, field)
        return params.merge('horizontal_gap' => value, 'vertical_gap' => value)
      end
      if field == 'gap_split' && raw == false && params['vertical_gap'] != params['horizontal_gap']
        keep = intent['keep']
        unless %w[vertical_gap horizontal_gap].include?(keep)
          raise Rejected.new('confirm_join', 'inner_gap')
        end

        return params.merge('gap_split' => false, 'vertical_gap' => params[keep], 'horizontal_gap' => params[keep])
      end

      result = change(params, field, raw)
      group, side = field.split('.', 2)
      if side && params["#{group}_linked"]
        result[group] = sides(result[group][side])
      elsif %w[vertical_gap horizontal_gap].include?(field) && !params['gap_split']
        result['gap_split'] = result['vertical_gap'] != result['horizontal_gap']
      end
      result
    end

    def change(params, field, raw)
      case field
      when *LINKS
        raise Rejected.new('choice', field) unless [true, false].include?(raw)

        params.merge(field => raw)
      when 'cols', 'rows'
        value = number(raw, field)
        raise Rejected.new('integer', field) unless value.positive? && value == value.to_i

        params.merge(field => value.to_i)
      when 'basis', 'mount'
        choices = field == 'basis' ? BASES : MOUNTS
        raise Rejected.new('choice', field) unless choices.include?(raw)

        params.merge(field => raw)
      when *LENGTHS
        params.merge(field => number(raw, field))
      else
        group, side = field.to_s.split('.', 2)
        unless %w[extension gap].include?(group) && SIDES.include?(side)
          raise Rejected.new('field', field)
        end

        params.merge(group => params.fetch(group).merge(side => number(raw, field)))
      end
    end

    def validate!(params)
      if params['cols'] * params['rows'] > MAX_CELLS
        raise Rejected.new('limit', 'grid', limit: MAX_CELLS)
      end
      if params['mount'] == 'inset' && params['basis'] != 'opening'
        raise Rejected.new('inset_basis', 'basis')
      end
      unless params['door_thickness'].positive?
        raise Rejected.new('positive', 'door_thickness', delta_mm: -params['door_thickness'])
      end

      %w[blank_top blank_bottom vertical_gap horizontal_gap].each do |key|
        raise Rejected.new('negative', key, delta_mm: -params[key]) if params[key].negative?
      end
      params['gap'].each do |side, value|
        raise Rejected.new('negative', "gap.#{side}", delta_mm: -value) if value.negative?
      end
    end

    def config(params)
      params.slice(*CONFIG_KEYS).merge('gap' => params['gap'].dup, 'extension' => params['extension'].dup)
    end

    def preset(basis, mount, extension)
      config(defaults.merge('basis' => basis, 'mount' => mount, 'extension' => sides(extension)))
    end

    # v0.1 的内嵌深度量到门背，旧边缝的平均值仅在载入时换算一次。
    def read_config(raw)
      raise Rejected.new('invalid_config', 'config') unless raw.is_a?(Hash) && raw.key?('mount')

      result = defaults
      CONFIG_KEYS.each do |field|
        next unless raw.key?(field)

        if %w[extension gap].include?(field)
          raise Rejected.new('invalid_config', field) unless raw[field].is_a?(Hash)

          SIDES.each do |side|
            result = change(result, "#{field}.#{side}", raw[field][side])
          end
        else
          result = change(result, field, raw[field])
        end
      end
      unless raw.key?('basis')
        inset = result['mount'] == 'inset'
        needs_opening = inset || result['extension'].values.any?(&:positive?)
        result['basis'] = needs_opening ? 'opening' : 'outer'
        if inset
          depth = number(raw.fetch('inset_depth', result['door_thickness']), 'inset_depth')
          result['offset'] = result['door_thickness'] - depth
        end
        gap = result['gap']
        result['vertical_gap'] = gap['left'] / 2.0 + gap['right'] / 2.0
        result['horizontal_gap'] = gap['top'] / 2.0 + gap['bottom'] / 2.0
      end
      %w[extension gap].each do |group|
        flag = "#{group}_linked"
        result[flag] = result[group].values.uniq.size == 1 unless raw.key?(flag)
      end
      result['gap_split'] = true if result['vertical_gap'] != result['horizontal_gap']
      validate!(result)
      config(result)
    end
  end
end

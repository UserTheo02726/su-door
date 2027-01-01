# frozen_string_literal: true

require 'strscan'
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
    SIDES = %w[top right bottom left].freeze
    OPENINGS = %w[left right up down].freeze
    LINKS = %w[extension_linked gap_linked gap_split].freeze
    CONFIG_KEYS = %w[door_thickness offset extension gap vertical_gap horizontal_gap].freeze
    LENGTHS = %w[blank_top blank_bottom door_thickness offset vertical_gap horizontal_gap].freeze

    # 只识别十进制数和四则运算。每一步都检查溢出，避免中间结果被后续运算掩盖。
    class Expression
      def initialize(text, field)
        @scanner = StringScanner.new(text.tr('×÷＋＊／（）−－', '*/+*/()-'))
        @field = field
      end

      def parse
        result = expression(0)
        raise Rejected.new('expression', @field) unless @scanner.eos?

        result
      end

      private

      def take(pattern)
        @scanner.skip(/\s*/)
        @scanner.scan(pattern)
      end

      def expression(depth)
        value = product(depth)
        while (op = take(/[+-]/))
          right = product(depth)
          value = finite(op == '+' ? value + right : value - right)
        end
        value
      end

      def product(depth)
        value = factor(depth)
        while (op = take(%r{[*/]}))
          right = factor(depth)
          raise Rejected.new('division_by_zero', @field) if op == '/' && right.zero?

          value = finite(op == '*' ? value * right : value / right)
        end
        value
      end

      def factor(depth)
        sign = 1
        while (op = take(/[+-]/))
          sign = -sign if op == '-'
        end
        if take(/\(/)
          raise Rejected.new('expression', @field) if depth >= 64

          value = expression(depth + 1)
          raise Rejected.new('expression', @field) unless take(/\)/)
        else
          number = take(/(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][+-]?\d+)?/)
          raise Rejected.new('expression', @field) unless number

          value = finite(number.to_f)
        end
        sign * value
      end

      def finite(value)
        raise Rejected.new('non_finite', @field) unless value.finite?

        value
      end
    end

    module_function

    def sides(value)
      SIDES.to_h { |side| [side, value] }
    end

    def defaults
      {
        'cols' => 2, 'rows' => 1, 'blank_top' => 0.0, 'blank_bottom' => 0.0,
        'door_thickness' => 18.0, 'offset' => 0.0,
        'extension' => sides(0.0), 'gap' => sides(2.0),
        'vertical_gap' => 2.0, 'horizontal_gap' => 2.0,
        'extension_linked' => true, 'gap_linked' => true, 'gap_split' => false
      }
    end

    def number(value, field)
      return Expression.new(value, field).parse if value.is_a?(String)
      raise Rejected.new('number', field) unless value.is_a?(Numeric)

      result = Float(value, exception: false)
      raise Rejected.new('non_finite', field) unless result&.finite?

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

    # 直接调用布局、会话编辑和配置导入共用数值解析与校验。
    def normalize(params)
      obsolete = %w[basis mount].find { |key| params.key?(key) }
      raise Rejected.new('field', obsolete) if obsolete

      result = params.dup
      %w[cols rows].each { |key| result = change(result, key, params[key]) }
      LENGTHS.each { |key| result[key] = number(params[key], key) }
      %w[extension gap].each do |group|
        values = params[group]
        raise Rejected.new('field', group) unless values.is_a?(Hash)

        result[group] = SIDES.to_h { |side| [side, number(values[side], "#{group}.#{side}")] }
      end
      validate!(result)
      result
    end

    def validate!(params)
      if params['cols'] * params['rows'] > MAX_CELLS
        raise Rejected.new('limit', 'grid', limit: MAX_CELLS)
      end
      unless params['door_thickness'].positive?
        raise Rejected.new('positive', 'door_thickness', delta_mm: -params['door_thickness'])
      end

      %w[vertical_gap horizontal_gap].each do |key|
        raise Rejected.new('negative', key, delta_mm: -params[key]) if params[key].negative?
      end
      params['gap'].each do |side, value|
        raise Rejected.new('negative', "gap.#{side}", delta_mm: -value) if value.negative?
      end
    end

    def config(params)
      params.slice(*CONFIG_KEYS).merge('gap' => params['gap'].dup, 'extension' => params['extension'].dup)
    end

    def preset(extension, offset = 0.0)
      values = config(defaults.merge('extension' => sides(extension), 'offset' => offset))
      values.each_value(&:freeze)
      values.freeze
    end

    def read_config(raw)
      unless raw.is_a?(Hash) && (raw.keys & (CONFIG_KEYS + %w[mount basis])).any?
        raise Rejected.new('invalid_config', 'config')
      end

      values = defaults.merge(raw.slice(*CONFIG_KEYS))
      migrate_legacy!(values, raw) if raw.key?('basis') || raw.key?('mount')
      config(normalize(values))
    end

    # 旧内嵌配置有两种量法。带基准的进退量指向门正面，更早的深度直接量到门背。
    def migrate_legacy!(values, raw)
      basis = raw['basis']
      mount = raw['mount']
      unless %w[overlay inset].include?(mount) && (!raw.key?('basis') || %w[outer opening].include?(basis))
        raise Rejected.new('invalid_config', 'config')
      end
      if mount == 'inset'
        values['extension'] = sides(0.0)
        values['offset'] = if basis
                             number(values['offset'], 'offset') - number(values['door_thickness'], 'door_thickness')
                           else
                             -number(raw.fetch('inset_depth', values['door_thickness']), 'inset_depth')
                           end
      elsif basis == 'opening' && !raw.key?('extension')
        values['extension'] = sides(18.0)
      end
      return if basis

      gap = values['gap']
      raise Rejected.new('invalid_config', 'gap') unless gap.is_a?(Hash)

      { 'vertical_gap' => %w[left right], 'horizontal_gap' => %w[top bottom] }.each do |key, (a, b)|
        values[key] = number(gap[a], "gap.#{a}") / 2 + number(gap[b], "gap.#{b}") / 2
      end
    end
  end
end

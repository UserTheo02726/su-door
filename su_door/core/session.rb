# frozen_string_literal: true

require_relative 'layout'

module SuDoor
  # 单次命令的唯一有效快照。候选状态校验通过后才替换，失败输入由面板保留。
  class Session
    attr_reader :state

    def initialize(region)
      params = Params.defaults
      @picked = region
      @extensions = { 'outer' => params['extension'], 'opening' => Params.sides(Params::OPENING_EXTENSION) }
      @state = { 'region' => region, 'params' => params, 'revision' => 0, 'layout' => nil }
      @state['layout'] = Layout.compute(region, params)
    rescue Rejected => e
      @state['error'] = e.details
    end

    def apply(intent)
      params = @state['params']
      layout = @state['layout']
      region = @state['region']
      case intent.fetch('type')
      when 'set'
        field = intent['field']
        params = Params.change(params, field, intent['value'])
        if field == 'basis'
          params = params.merge('extension' => @extensions.fetch(params['basis']))
        end
        candidate = Layout.compute(region, params, layout)
        inherit_grid!(layout, candidate, intent) if layout && grid_changed?(params)
      when 'resize'
        candidate = Layout.compute(region, params, layout, resize: intent)
      when 'opening'
        raise Rejected.new('count', 'grid') unless layout

        candidate = Layout.change_opening(layout, intent['id'], intent['opening'])
      when 'apply_config'
        config = Params.read_config(intent['config'])
        if (!intent['config'].key?('basis') || config['basis'] != params['basis']) && !intent['confirmed']
          raise Rejected.new('confirm_basis', config['basis'])
        end
        params = params.merge(config)
        candidate = Layout.compute(region, params, layout)
      when 'flip'
        region = region['flipped'] ? @picked : flip(@picked)
        candidate = layout
      else
        raise Rejected.new('field', 'type')
      end

      if candidate != layout || params != @state['params'] || region != @state['region']
        @extensions[params['basis']] = params['extension']
        @state = { 'region' => region, 'params' => params, 'layout' => candidate,
                   'revision' => @state['revision'] + 1 }
      end
      { 'ok' => true }
    rescue Rejected => e
      { 'ok' => false, 'error' => e.details }
    end

    def check_generation!(count)
      layout = @state['layout']
      raise Rejected.new('count', 'grid') unless layout && count == layout['count']

      Params.validate!(@state['params'])
      Layout.validate!(layout, @state['params'])
    end

    private

    def grid_changed?(params)
      params.values_at('cols', 'rows') != @state['params'].values_at('cols', 'rows')
    end

    def inherit_grid!(before, after, intent)
      # 只在成品四边仍对应时继承开向，避免用旧行列编号覆盖新格。
      keys = %w[x y w h]
      custom = before['doors'].reject { |door| door['opening'] == Layout.default_opening(door['col']) }
      changes = custom.to_h { |door| [door.values_at(*keys), door] }
      after['doors'].each do |door|
        match = changes.delete(door.values_at(*keys))
        door['opening'] = match['opening'] if match
      end
      manual = before['widths'].uniq.size > 1 || before['heights'].uniq.size > 1
      return if intent['confirmed'] || (!manual && changes.empty?)

      ids = (manual ? before['doors'] : changes.values).map { |door| door['id'] }
      raise Rejected.new('confirm_grid', 'grid', ids: ids, count: after['count'])
    end

    def flip(region)
      origin = region['origin_mm'].zip(region['u']).map { |point, axis| point + axis * region['width_mm'] }
      region.merge('origin_mm' => origin, 'u' => region['u'].map(&:-@), 'n' => region['n'].map(&:-@),
                   'flipped' => !region['flipped'])
    end
  end
end

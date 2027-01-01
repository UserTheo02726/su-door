# frozen_string_literal: true

require_relative 'layout'

module SuDoor
  # 单次命令的唯一有效快照。候选状态校验通过后才替换，失败输入由面板保留。
  class Session
    attr_reader :state

    def initialize(region)
      params = Params.defaults
      @picked = region
      @extensions = {
        'outer' => params.slice('extension', 'extension_linked'),
        'opening' => { 'extension' => Params.sides(Params::OPENING_EXTENSION), 'extension_linked' => true }
      }
      @state = { 'region' => region, 'params' => params, 'revision' => 0, 'layout' => nil,
                 'selection' => [], 'can_pair' => false }
      @state['layout'] = Layout.compute(region, params)
    rescue Rejected => e
      @state['error'] = e.details
    end

    def apply(intent)
      params = @state['params']
      layout = @state['layout']
      region = @state['region']
      reset_selection = false
      case intent.fetch('type')
      when 'select'
        return select_doors(intent)
      when 'set'
        params = Params.edit(params, intent)
        params = params.merge(@extensions.fetch(params['basis'])) if intent['field'] == 'basis'
        candidate = Layout.compute(region, params, layout)
        reset_selection = grid_changed?(params)
        inherit_grid!(layout, candidate, intent) if layout && reset_selection
      when 'resize'
        candidate = Layout.compute(region, params, layout, resize: intent)
      when 'opening', 'batch_opening', 'pair'
        raise Rejected.new('count', 'grid') unless layout

        ids = intent['type'] == 'opening' ? [intent['id']] : @state['selection']
        direction = intent['type'] == 'pair' ? 'pair' : intent['opening']
        candidate = Opening.apply(layout, ids, direction)
      when 'apply_config'
        params = configured(params, intent)
        candidate = Layout.compute(region, params, layout)
      when 'repick'
        region = intent.fetch('region')
        params = configured(params, intent) if intent.key?('config')
        candidate = Layout.compute(region, params, layout)
        @picked = region
      when 'flip'
        region = region['flipped'] ? @picked : flip(@picked)
        candidate = layout
      else
        raise Rejected.new('field', 'type')
      end

      if candidate != layout || params != @state['params'] || region != @state['region']
        @extensions[params['basis']] = params.slice('extension', 'extension_linked')
        @state = @state.merge('region' => region, 'params' => params, 'layout' => candidate,
                              'revision' => @state['revision'] + 1)
        @state.delete('error') if candidate
        @state.merge!('selection' => [], 'can_pair' => false) if reset_selection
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

    def configured(params, intent)
      config = Params.read_config(intent['config'])
      if (!intent['config'].key?('basis') || config['basis'] != params['basis']) && !intent['confirmed']
        raise Rejected.new('confirm_basis', config['basis'])
      end
      config.merge!(@extensions.fetch(config['basis'])) if config['mount'] == 'inset'
      params.merge(config)
    end

    def select_doors(intent)
      layout = @state['layout']
      raise Rejected.new('count', 'grid') unless layout

      ids = intent['ids']
      if intent['toggle']
        original = @state['selection']
        ids = (original - ids) + (ids - original)
      end
      selected = Opening.selected(layout, ids)
      @state = @state.merge('selection' => selected.map { |door| door['id'] }, 'can_pair' => Opening.pair?(selected))
      { 'ok' => true }
    end

    def grid_changed?(params)
      params.values_at('cols', 'rows') != @state['params'].values_at('cols', 'rows')
    end

    def inherit_grid!(before, after, intent)
      # 只在成品四边仍对应时继承开向，避免用旧行列编号覆盖新格。
      keys = %w[x y w h]
      custom = before['doors'].reject { |door| door['opening'] == Layout.default_opening(door['col']) }
      changes = custom.to_h { |door| [door.values_at(*keys), door] }
      after['doors'].map! do |door|
        match = changes.delete(door.values_at(*keys))
        match ? Opening.orient(door, match['opening']) : door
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

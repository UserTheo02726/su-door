# frozen_string_literal: true

require_relative 'layout'

module SuDoor
  # 单次命令的唯一有效快照。候选状态校验通过后才替换，失败输入由面板保留。
  class Session
    attr_reader :state

    def initialize(region)
      params = Params.defaults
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
        candidate = Layout.compute(region, params, layout)
        reset_selection = grid_changed?(params)
        check_grid_change!(layout, candidate) if layout && reset_selection && !intent['confirmed']
      when 'resize'
        candidate = Layout.compute(region, params, layout, resize: intent)
      when 'lock'
        candidate = Layout.compute(region, params, layout, lock: intent)
      when 'equalize'
        ids = intent.fetch('ids', @state['selection'])
        raise Rejected.new('selection', 'doors') unless ids.is_a?(Array)

        candidate = Layout.compute(region, params, layout, equalize: ids)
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
      else
        raise Rejected.new('field', 'type')
      end

      if candidate != layout || params != @state['params'] || region != @state['region']
        @state = @state.merge('region' => region, 'params' => params, 'layout' => candidate,
                              'revision' => @state['revision'] + 1)
        @state.delete('error') if candidate
        @state.merge!('selection' => [], 'can_pair' => false) if reset_selection
      end
      { 'ok' => true }
    rescue Rejected => e
      { 'ok' => false, 'error' => e.details }
    end

    def output
      raise Rejected.new('count', 'grid') unless @state['layout']

      Layout.export(@state['region'], @state['params'], @state['layout'])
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
      params.merge(config).merge(
        'extension_linked' => config['extension'].values.uniq.one?,
        'gap_linked' => config['gap'].values.uniq.one?,
        'gap_split' => config['vertical_gap'] != config['horizontal_gap']
      )
    end

    def select_doors(intent)
      layout = @state['layout']
      raise Rejected.new('count', 'grid') unless layout

      ids = intent['ids']
      raise Rejected.new('selection', 'doors') unless ids.is_a?(Array)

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

    def check_grid_change!(before, after)
      axis, key = before['widths'].size == after['widths'].size ? %w[row heights] : %w[col widths]
      locks = before['locks'][axis]
      source = Layout.sources(locks, after[key].size, axis)
      retained = source.compact.to_h { |i| [i, true] }
      # 新网格会重分未锁尺寸。仅在丢失手动比例或移除自定义开向时确认。
      manual = before[key].reject.with_index { |_, i| locks[i] }.uniq.size > 1
      lost = before['doors'].select do |door|
        index = door[axis]
        (manual && !locks[index]) ||
          (!retained[index] && door['opening'] != Layout.default_opening(door['col']))
      end
      return if lost.empty?

      raise Rejected.new('confirm_grid', 'grid', ids: lost.map { |door| door['id'] }, count: after['count'])
    end
  end
end

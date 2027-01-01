# frozen_string_literal: true

require_relative 'layout'

module SuDoor
  # 单次命令的唯一有效快照。候选状态校验通过后才替换，失败输入由面板保留。
  class Session
    attr_reader :state

    def initialize(region)
      @undo = []
      @redo = []
      params = Params.defaults
      @state = { 'region' => region, 'params' => params, 'revision' => 0, 'layout' => nil,
                 'selection' => [], 'can_pair' => false, 'can_undo' => false, 'can_redo' => false }
      @state['layout'] = Layout.compute(region, params)
    rescue Rejected => e
      @state['error'] = e.details
    end

    # 生成成功后进入等待下一次拾取：保留参数设置，清空本次取区、锁、选区和历史。
    def reset_for_next_pick
      params = Marshal.load(Marshal.dump(@state['params']))
      @undo.clear
      @redo.clear
      @state = {
        'region' => nil, 'params' => params, 'revision' => @state['revision'] + 1,
        'layout' => nil, 'selection' => [], 'can_pair' => false,
        'can_undo' => false, 'can_redo' => false
      }
      { 'ok' => true }
    end

    def apply(intent)
      params = @state['params']
      layout = @state['layout']
      region = @state['region']
      reset_selection = false
      fresh_pick = false
      type = intent.fetch('type')
      raise Rejected.new('pending', 'region') if region.nil? && type != 'repick'

      case type
      when 'undo'
        return restore(@undo, @redo)
      when 'redo'
        return restore(@redo, @undo)
      when 'select'
        return select_doors(intent)
      when 'set'
        if intent['field'] == 'widths' || (intent.key?('widths') && !intent.key?('field'))
          candidate = with_widths(region, params, layout, intent.fetch('widths', intent['value']))
        else
          params = Params.edit(params, intent)
          candidate = Layout.compute(region, params, layout)
          candidate = with_widths(region, params, candidate, intent['widths']) if intent.key?('widths')
        end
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
        candidate = layout ? Layout.compute(region, params, layout) : Layout.compute(region, params)
        fresh_pick = @state['region'].nil?
      else
        raise Rejected.new('field', 'type')
      end

      if candidate != layout || params != @state['params'] || region != @state['region']
        if fresh_pick
          @undo.clear
          @redo.clear
        else
          @undo << @state
          @redo.clear
        end
        publish(@state.merge('region' => region, 'params' => params, 'layout' => candidate))
        @state.delete('error') if candidate
        @state.merge!('selection' => [], 'can_pair' => false) if reset_selection || fresh_pick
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

    # 快照只替换不原地编辑。撤销也要递增版本，避免迟到的请求命中旧版本。
    def publish(snapshot)
      @state = snapshot.merge('revision' => @state['revision'] + 1,
                              'can_undo' => !@undo.empty?, 'can_redo' => !@redo.empty?)
    end

    def restore(source, destination)
      unless source.empty?
        destination << @state
        publish(source.pop)
      end
      { 'ok' => true }
    end

    def with_widths(region, params, layout, raw)
      unless layout && raw.is_a?(Array) && raw.size == params['cols']
        raise Rejected.new('count', 'widths')
      end

      widths = raw.map.with_index do |value, i|
        width = Params.number(value, 'widths')
        raise Rejected.new('positive', 'col', index: i, delta_mm: -width) unless width.positive?

        delta = (width - layout['widths'][i]).abs
        if layout['locks']['col'][i] && !delta.zero?
          raise Rejected.new('locked', 'col', index: i, locks: [i], delta_mm: delta)
        end
        width
      end
      # 先拒绝不闭合的输入，禁止让比例分配掩盖误差。
      Layout.check_edge(SuDoor.total(widths), SuDoor.total(layout['widths']), 'col')
      candidate = Layout.compute(region, params, layout.merge('widths' => widths))
      raise Rejected.new('closure', 'col') unless candidate['widths'] == widths

      candidate
    end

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

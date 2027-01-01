# frozen_string_literal: true

require 'json'
require 'sketchup.rb'
require_relative '../core/session'
require_relative 'reference'
require_relative 'config_store'
require_relative 'preview_tool'
require_relative 'pick_tool'

module SuDoor
  module DialogController
    UI_DIR = File.expand_path('../ui', __dir__)

    class << self
      attr_reader :current

      def open_for_space(region)
        return @current.focus if @current

        @current = Panel.new(region)
        @current.open
      rescue StandardError => e
        @current&.close
        warn "[su-door] 打开参数面板失败：#{e.message}"
        UI.messagebox("su-door：打开参数面板失败，#{e.message}")
      end

      def session_closed(panel)
        @current = nil if @current.equal?(panel)
      end
    end

    # 只负责宿主生命周期、请求顺序与副作用。布局编辑由纯会话执行。
    class Panel
      PICK_METHODS = { 'face' => :face, 'diag' => :two_points, '3pt' => :three_points }.freeze

      def initialize(region, store: ConfigStore.default_store)
        @session = Session.new(region) if region
        @store = store
        @model = Sketchup.active_model
        # 取区可随面板历史恢复，保留拾取当时的几何快照，不能在撤销时重新采样。
        @references = {}.compare_by_identity
        @references[region] = Reference.new(@model, region) if region
        @last_seq = 0
        @closed = false
        @generating = false
        @invalid = {}
        @pending = nil
        @last_pick_mode = pick_mode_from_region(region)
        @picker_mode = nil
        @picker_active = false
        @waiting_pick = false
        @pick_seq = nil
      end

      def open
        @dialog = UI::HtmlDialog.new(
          dialog_title: 'su-door 门板设计', preferences_key: 'su-door.dialog.v3',
          scrollable: false, resizable: true, width: 1120, height: 760,
          min_width: 920, min_height: 620, style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dialog.add_action_callback('dialog_ready') { |_ctx| send_state(snapshot(0)) }
        @dialog.add_action_callback('dispatch') { |_ctx, payload| receive(payload) }
        @dialog.add_action_callback('cancel') { |_ctx| handle_cancel_action }
        @dialog.add_action_callback('close') { |_ctx| close unless @generating }
        @dialog.add_action_callback('cancel_pick') { |_ctx| cancel_pick }
        @dialog.add_action_callback('switch_pick') { |_ctx, payload| switch_pick(payload) }
        @dialog.set_file(File.join(UI_DIR, 'dialog.html'))
        @dialog.set_on_closed { close(window_closed: true) }
        @dialog.show
        @dialog.center
        @preview = PreviewTool.new(@model) { close unless @generating }
        @preview.update(@session) if @session
        self
      end

      def focus
        @dialog&.bring_to_front
        true
      end

      def close(window_closed: false)
        return if @closed

        @closed = true
        cancel_pick
        @picker_active = false
        @waiting_pick = false
        @pick_seq = nil
        @preview&.close
        @references.each_value(&:close)
        @references.clear
        DialogController.session_closed(self)
        @dialog&.close unless window_closed
      end

      def cancel_draft
        return { 'notice' => '' } if @closed || @generating

        @picker = nil
        @picker_active = false
        @picker_mode = nil
        @waiting_pick = false
        @pick_seq = nil
        @invalid = {}
        @pending = nil
        @references.each_value(&:close)
        @references.clear
        if @session
          @session.reset_for_next_pick
          @preview&.update(@session, activate: false)
        end
        notify_picking_state(false, @last_pick_mode)
        schedule_tool_switch(nil)
        { 'notice' => '已取消当前草稿，可重新拾取矩形面' }
      end
      alias cancel cancel_draft

      def request(data)
        return if @closed || @generating

        seq = data.fetch('seq')
        return unless seq.is_a?(Integer) && seq > @last_seq

        intent = data.fetch('intent')
        return if @picker && !@waiting_pick && intent['type'] != 'cancel'

        @last_seq = seq
        raise Rejected.new('stale', 'revision') unless data['revision'] == panel_state['revision']
        if intent['type'] == 'cancel'
          result = cancel_draft
          return snapshot(seq).merge(result)
        end

        if @waiting_pick
          raise Rejected.new('pending', 'grid') unless intent['type'] == 'repick'

          return adopt_waiting_pick(seq, intent)
        end
        if @pending
          case intent['type']
          when 'dismiss'
            @pending = nil
            return snapshot(seq)
          when 'accept'
            intent = @pending.merge('confirmed' => true, 'keep' => intent['keep'])
            @pending = nil
          else
            raise Rejected.new('pending', 'grid')
          end
        else
          intent = intent.except('confirmed')
        end

        return start_repick(seq, intent) if intent['type'] == 'repick'
        raise Rejected.new('invalid', 'region', message: '请先拾取矩形面') unless @session

        revision = @session.state['revision']
        result = execute(intent)
        return if @closed

        if !(result && result['waiting_pick']) && revision != @session.state['revision']
          @preview&.update(@session)
        end
        error = result['error']
        @pending = intent if error && error['code'].start_with?('confirm_')
        snapshot(seq).merge(result)
      rescue Rejected => e
        snapshot(seq).merge('error' => e.details)
      rescue StandardError => e
        warn "[su-door] 面板操作失败：#{e.class}: #{e.message}"
        snapshot(seq).merge('error' => { 'code' => 'host', 'message' => e.message })
      end

      private

      # 首次拾取前只显示默认参数，不创建虚拟取区或可撤销的布局。
      def panel_state
        return @session.state if @session

        { 'revision' => 0, 'params' => Params.defaults, 'region' => nil, 'layout' => nil, 'selection' => [] }
      end

      def pick_mode_from_region(region)
        return :face unless region

        case region['mode']
        when 'two_points' then :two_points
        when 'three_points' then :three_points
        else :face
        end
      end

      def reference
        @references.fetch(@session.state['region'])
      end

      def execute(intent)
        type = intent.fetch('type')
        case type
        when 'generate'
          raise Rejected.new('invalid', 'grid') unless @invalid.empty?

          generate(intent.fetch('count'))
        when 'save_config', 'load_config', 'delete_config'
          raise Rejected.new('invalid', 'config') unless @invalid.empty?

          configure(intent)
        when 'discard'
          @invalid.delete(intent['key'])
          {}
        when 'undo', 'redo'
          raise Rejected.new('invalid', 'grid') unless @invalid.empty?

          @session.apply(intent)
        when 'set', 'resize', 'opening', 'lock', 'equalize', 'select', 'batch_opening', 'pair'
          field = intent['field']
          if type == 'set' && (%w[rows cols gap_split widths].include?(field) || intent.key?('widths')) &&
             (@invalid.keys - [field]).any?
            raise Rejected.new('invalid', 'grid')
          end
          result = @session.apply(intent)
          if type == 'resize' || (type == 'set' && field && field != 'widths' && !Params::LINKS.include?(field))
            key = type == 'set' ? field : "#{intent['axis']}.#{intent['index']}"
            if result['ok']
              @invalid.delete(key)
            elsif !result['error']['code'].start_with?('confirm_')
              @invalid[key] = result['error']
            end
          end
          result
        else
          raise Rejected.new('field', 'type')
        end
      end

      def configure(intent)
        name = ConfigStore.normalize_name(intent['name'])
        case intent['type']
        when 'save_config'
          raise Rejected.new('invalid', 'config') unless @session.state['layout']

          values = Params.config(@session.state['params'])
          result = ConfigStore.save_config(name, values, overwrite: intent['confirmed'], store: @store)
          if result[:confirm]
            return { 'error' => { 'code' => 'confirm_save', 'target' => name } }
          end
        when 'load_config'
          config = config_values(intent)
          applied = @session.apply(intent.merge('type' => 'apply_config', 'config' => config))
          return applied unless applied['ok']

          return { 'selected' => name, 'preset' => intent['preset'], 'notice' => "已载入配置「#{name}」" }
        when 'delete_config'
          raise ArgumentError, '内置配置不可删除' if intent['preset']

          return { 'error' => { 'code' => 'confirm_delete', 'target' => name } } unless intent['confirmed']

          result = ConfigStore.delete_config(name, store: @store)
        end
        raise ArgumentError, result[:error] unless result[:ok]

        deleted = intent['type'] == 'delete_config'
        { 'selected' => deleted ? '' : name, 'notice' => "已#{deleted ? '删除' : '保存'}配置「#{name}」" }
      end

      def config_values(intent)
        name = ConfigStore.normalize_name(intent['name'])
        return ConfigStore::PRESETS[name] if intent['preset']

        ConfigStore.load_config(name, store: @store)
      end

      # 保持同一个面板及草稿，取区结束时才响应原请求，防止迟到的输入越过重取。
      def start_repick(seq, intent)
        raise Rejected.new('invalid', 'grid') unless @invalid.empty?
        raise Rejected.new('context', 'region') unless @model.valid? && Sketchup.active_model == @model
        if Reference.shared?(@model)
          raise Rejected.new('shared', 'region', message: '请退出共享组件编辑层后再拾取')
        end

        mode = PICK_METHODS.fetch(intent['method']) { raise Rejected.new('choice', 'method') }
        @waiting_pick = false
        activate_picker(mode, seq)
        nil
      rescue StandardError
        picker, @picker = @picker, nil
        @picker_active = false
        @picker_mode = nil
        @pick_seq = nil
        schedule_tool_switch(nil) if picker && @model.valid? && @model.tools.active_tool.equal?(picker)
        raise
      end

      def activate_picker(mode, seq)
        @pick_seq = seq
        @picker_mode = mode
        @last_pick_mode = mode
        @picker_active = false
        picker = nil
        picker = PickTool.new(
          mode,
          on_mode: proc { |current| picker_mode_changed(picker, current) },
          on_complete: proc { |region| finish_repick(picker, @pick_seq, region) },
          on_cancel: proc { finish_repick(picker, @pick_seq, nil) },
          on_activate: proc { picker_activated(picker) },
          on_deactivate: proc { picker_deactivated(picker) }
        )
        @picker = picker
        schedule_tool_switch(picker, picker: picker)
      end

      def picker_activated(tool)
        return if @closed
        return unless @picker.equal?(tool)

        @picker_active = true
        show_pick_method(@picker_mode)
        notify_picking_state(true, @picker_mode)
      end

      def picker_mode_changed(tool, mode)
        return if @closed
        return unless @picker.equal?(tool)

        @picker_mode = mode
        @last_pick_mode = mode
        notify_picking_state(@picker_active, mode)
      end

      def picker_deactivated(tool)
        return if @closed
        return unless @picker.equal?(tool)

        seq = @pick_seq || @last_seq
        @picker = nil
        @picker_active = false
        @picker_mode = nil
        @waiting_pick = false
        @pick_seq = nil
        notify_picking_state(false, @last_pick_mode)
        send_state(snapshot(seq).merge('notice' => '已退出拾取')) if seq
      end

      def notify_picking_state(active, mode)
        key = PICK_METHODS.key(mode || :face) || 'face'
        @dialog&.execute_script(
          "window.SuDoor.picking_state(#{active ? 'true' : 'false'}, #{JSON.generate(key)}, #{@last_seq})"
        )
      end

      # HtmlDialog 回调内不能同步切工具；延后到当前提交/回调栈结束后执行。
      def schedule_tool_switch(tool, picker: nil)
        model = @model
        run = proc do
          next if @closed
          next unless model && model.valid? && Sketchup.active_model == model
          next if picker && !@picker.equal?(picker)

          model.select_tool(tool)
          model.active_view.invalidate if model.respond_to?(:active_view) && model.active_view
        end
        if defined?(UI) && UI.respond_to?(:start_timer)
          UI.start_timer(0.0, false) { run.call }
        else
          run.call
        end
      end

      def adopt_waiting_pick(seq, intent)
        raise Rejected.new('context', 'region') unless @model.valid? && Sketchup.active_model == @model

        mode = PICK_METHODS.fetch(intent['method']) { raise Rejected.new('choice', 'method') }
        @waiting_pick = false
        @pick_seq = seq
        @last_pick_mode = mode
        if @picker
          previous_mode = @picker_mode
          @picker_mode = mode
          if previous_mode != mode
            @picker.switch_mode(mode, @model.active_view)
          elsif @picker_active
            show_pick_method(mode)
            notify_picking_state(true, mode)
          end
        else
          activate_picker(mode, seq)
        end
        nil
      end

      def show_pick_method(mode)
        @dialog&.execute_script("window.SuDoor.picking(#{JSON.generate(PICK_METHODS.key(mode))}, #{@last_seq})")
      end

      # 切换方式继续使用同一条未完成的拾取请求。
      def switch_pick(payload)
        return unless @picker && @model.valid? && Sketchup.active_model == @model

        data = JSON.parse(payload)
        return unless data['seq'] == @last_seq

        mode = PICK_METHODS.fetch(data['method'])
        @picker.switch_mode(mode, @model.active_view)
        @last_pick_mode = mode
        @picker_mode = mode
      rescue JSON::ParserError, KeyError => e
        warn "[su-door] 无效的拾取方式：#{e.message}"
      end

      def cancel_pick
        @picker&.onCancel(1, @model.active_view) if @picker && @model.valid?
      end

      def finish_repick(picker, seq, region)
        return unless @picker.equal?(picker) && seq == @last_seq

        @picker = nil
        @picker_active = false
        @picker_mode = nil
        @pick_seq = nil
        @waiting_pick = false
        return if @closed

        notify_picking_state(false, @last_pick_mode)
        result = region ? replace_region(region) : { 'notice' => '已取消拾取' }
        @preview&.update(@session) if @session
        if @model && @model.valid? && @model.respond_to?(:active_view) && @model.active_view
          @model.active_view.invalidate
        end
        send_state(snapshot(seq).merge(result))
        focus
      rescue StandardError => e
        warn "[su-door] 重新拾取失败：#{e.message}"
        send_state(snapshot(seq).merge('error' => { 'code' => 'host', 'message' => e.message }))
      end

      def replace_region(region)
        raise Rejected.new('context', 'region') unless @model.valid? && Sketchup.active_model == @model

        fresh = Reference.new(@model, region)
        fresh.check!
        result = if @session
                   @session.apply('type' => 'repick', 'region' => region)
                 else
                   @session = Session.new(region)
                   { 'ok' => true }
                 end
        return result unless result['ok']

        key = @session.state['region']
        @references[key]&.close
        @references[key] = fresh
        result
      rescue Rejected => e
        { 'error' => e.details }
      ensure
        fresh&.close unless @references.value?(fresh)
      end

      def generate(count)
        @session.check_generation!(count)
        @generating = true
        result = Builder.build(@session, reference)
        reset_after_generation
        notice = "已生成 #{result['count']} 扇门板，可继续拾取下一个矩形面"
        Sketchup.set_status_text("su-door：#{notice}")
        { 'notice' => notice, 'waiting_pick' => PICK_METHODS.key(@last_pick_mode) }
      ensure
        @generating = false
      end

      def reset_after_generation
        @references.each_value(&:close)
        @references.clear
        @session.reset_for_next_pick
        @invalid = {}
        @pending = nil
        @preview&.update(@session, activate: false)
        @model.active_view.invalidate if @model && @model.valid? && @model.respond_to?(:active_view) && @model.active_view
        mode = @last_pick_mode || :face
        @waiting_pick = true
        activate_picker(mode, @last_seq)
      end

      def handle_cancel_action
        return if @closed || @generating

        result = cancel_draft
        send_state(snapshot(@last_seq).merge(result))
      end

      def snapshot(seq)
        {
          'seq' => seq, 'state' => panel_state, 'invalid' => @invalid.dup,
          'configs' => config_names, 'presets' => ConfigStore::PRESETS.keys,
          'reference_error' => @session && @session.state['region'] ? reference_error : nil,
          'picking_active' => !@picker.nil? && @picker_active,
          'pick_tool' => PICK_METHODS.key(@picker_mode || @last_pick_mode || :face) || 'face',
          'version' => VERSION
        }
      end

      def reference_error
        return nil unless @session&.state&.fetch('region', nil)

        reference.check!
        nil
      rescue Rejected => e
        e.details
      end

      def config_names
        ConfigStore.config_names(store: @store)
      rescue StandardError => e
        warn "[su-door] 读取配置失败：#{e.message}"
        []
      end

      def receive(payload)
        result = request(JSON.parse(payload))
        send_state(result) if result
      rescue JSON::ParserError => e
        warn "[su-door] 收到无效 JSON：#{e.message}"
        send_state(snapshot(nil).merge('error' => { 'code' => 'invalid' }))
      end

      def send_state(payload)
        return if @closed || !@dialog

        @dialog.execute_script("window.SuDoor.on_state(#{JSON.generate(payload)});")
      end
    end
  end
end

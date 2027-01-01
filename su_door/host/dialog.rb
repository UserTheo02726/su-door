# frozen_string_literal: true

require 'json'
require 'sketchup.rb'
require_relative '../core/session'
require_relative 'reference'
require_relative 'config_store'
require_relative 'builder'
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
      def initialize(region, store: ConfigStore.default_store)
        @session = Session.new(region)
        @store = store
        @model = Sketchup.active_model
        @reference = Reference.new(@model, region)
        @last_seq = 0
        @closed = false
        @generating = false
        @invalid = {}
        @pending = nil
      end

      def open
        @dialog = UI::HtmlDialog.new(
          dialog_title: 'su-door 门板设计', preferences_key: 'su-door.dialog.v2',
          scrollable: false, resizable: true, width: 1200, height: 850,
          min_width: 540, min_height: 380, style: UI::HtmlDialog::STYLE_DIALOG
        )
        @dialog.add_action_callback('dialog_ready') { |_ctx| send_state(snapshot(0)) }
        @dialog.add_action_callback('dispatch') { |_ctx, payload| receive(payload) }
        @dialog.add_action_callback('cancel') { |_ctx| close unless @generating }
        @dialog.add_action_callback('cancel_pick') { |_ctx| cancel_pick }
        @dialog.set_file(File.join(UI_DIR, 'dialog.html'))
        @dialog.set_on_closed { close(window_closed: true) }
        @dialog.show
        @dialog.center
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
        @reference.close
        DialogController.session_closed(self)
        @dialog&.close unless window_closed
      end

      def request(data)
        return if @closed || @generating || @picker

        seq = data.fetch('seq')
        return unless seq.is_a?(Integer) && seq > @last_seq

        @last_seq = seq
        raise Rejected.new('stale', 'revision') unless data['revision'] == @session.state['revision']

        intent = data.fetch('intent')
        if @pending
          case intent['type']
          when 'dismiss'
            @pending = nil
            return snapshot(seq)
          when 'accept'
            intent = @pending.merge('confirmed' => true, 'keep' => intent['keep'])
            @pending = nil
          when 'repick'
            raise Rejected.new('pending', 'grid') unless @pending['type'] == 'load_config'

            return start_repick(seq, @pending)
          else
            raise Rejected.new('pending', 'grid')
          end
        else
          intent = intent.except('confirmed')
        end

        return start_repick(seq) if intent['type'] == 'repick'

        result = execute(intent)
        return if @closed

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
        when 'set', 'resize', 'opening', 'flip', 'select', 'batch_opening', 'pair'
          if type == 'set' && %w[rows cols basis mount gap_split].include?(intent['field']) &&
             (@invalid.keys - [intent['field']]).any?
            raise Rejected.new('invalid', 'grid')
          end
          result = @session.apply(intent)
          if %w[set resize].include?(type) && !%w[mount basis gap_split gap_linked extension_linked].include?(intent['field'])
            key = type == 'set' ? intent['field'] : "#{intent['axis']}.#{intent['index']}"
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
      def start_repick(seq, config = nil)
        raise Rejected.new('invalid', 'grid') unless @invalid.empty?
        raise Rejected.new('context', 'region') unless Sketchup.active_model == @model
        raise Rejected.new('shared', 'region') if Reference.shared?(@model)

        @pending = nil
        @picker = PickTool.new(
          @session.state['region']['mode'],
          on_complete: proc { |region| finish_repick(seq, region, config) },
          on_cancel: proc { finish_repick(seq, nil, nil) }
        )
        if @dialog
          @window_size = @dialog.get_size
          @dialog.execute_script('window.SuDoor.picking(true)')
          @dialog.set_size(540, 380)
        end
        @model.select_tool(@picker)
        nil
      end

      def cancel_pick
        @picker&.onCancel(1, @model.active_view) if @picker && @model.valid?
      end

      def finish_repick(seq, region, config)
        return unless @picker && seq == @last_seq

        @picker = nil
        return if @closed

        @dialog&.set_size(*@window_size) if @window_size
        @dialog&.execute_script('window.SuDoor.picking(false)')
        result = region ? replace_region(region, config) : { 'notice' => '已取消重新拾取' }
        send_state(snapshot(seq).merge(result))
        focus
      rescue StandardError => e
        warn "[su-door] 重新拾取失败：#{e.message}"
        send_state(snapshot(seq).merge('error' => { 'code' => 'host', 'message' => e.message }))
      end

      def replace_region(region, config)
        raise Rejected.new('context', 'region') unless Sketchup.active_model == @model

        fresh = Reference.new(@model, region)
        fresh.check!
        intent = { 'type' => 'repick', 'region' => region, 'confirmed' => true }
        intent['config'] = config_values(config) if config
        result = @session.apply(intent)
        return result unless result['ok']

        @reference.close
        @reference = fresh
        result.merge!('selected' => config['name'], 'preset' => config['preset']) if config
        result
      rescue Rejected => e
        { 'error' => e.details }
      ensure
        fresh&.close unless @reference.equal?(fresh)
      end

      def generate(count)
        @session.check_generation!(count)
        @reference.check!
        @generating = true
        result = Builder.build(@session.state)
        close
        Sketchup.set_status_text("su-door：已生成 #{result['count']} 扇门，Ctrl+Z 可撤销整批")
      ensure
        @generating = false
      end

      def snapshot(seq)
        {
          'seq' => seq, 'state' => @session.state, 'invalid' => @invalid.dup,
          'configs' => config_names, 'presets' => ConfigStore::PRESETS.keys,
          'reference_error' => reference_error, 'version' => VERSION
        }
      end

      def reference_error
        @reference.check!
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

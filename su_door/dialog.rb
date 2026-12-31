# frozen_string_literal: true

require 'json'
require 'sketchup.rb'
require_relative 'version'
require_relative 'params'
require_relative 'layout'
require_relative 'pick_geometry'
require_relative 'config_store'
require_relative 'builder'

module SuDoor
  # 参数面板控制器：管理一个 HtmlDialog 会话及其与前端之间的 JSON 数据交换。
  # 所有 SketchUp API 交互保留在 Ruby 侧；前端只负责表单、预览与提示。
  module DialogController
    DIALOG_TITLE = EXTENSION_NAME
    UI_DIR = File.join(__dir__, 'ui')
    MODE_LABELS = { face: '选面', two_points: '两点', three_points: '三点' }.freeze

    class << self
      attr_reader :current

      def open_for_space(space)
        close
        session = Session.new(space)
        @current = session
        session.open
        session
      rescue StandardError => e
        warn "[su-door] 打开参数面板失败：#{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
        UI.messagebox("su-door：打开参数面板失败：#{e.message}")
        nil
      end

      def close
        session = @current
        @current = nil
        session&.close
      end

      def session_closed(session)
        @current = nil if @current.equal?(session)
      end
    end

    # 单次参数面板会话：持有画板区域、当前参数、当前布局与 HtmlDialog 实例。
    class Session
      attr_reader :space, :params, :layout

      def initialize(space)
        @space = space.dup
        prefs = load_last_preferences
        @params = Params.build(@space, prefs: prefs)
        @layout = Layout.compute(@space, @params)
        @dialog = nil
        @generating = false
        @saved_on_close = false
        @closed = false
      end

      def open
        @dialog = UI::HtmlDialog.new(
          dialog_title: DIALOG_TITLE,
          preferences_key: 'su-door.dialog.v1',
          scrollable: false,
          resizable: true,
          width: 1180,
          height: 800,
          min_width: 980,
          min_height: 640,
          style: UI::HtmlDialog::STYLE_DIALOG
        )
        register_callbacks
        @dialog.set_file(File.join(UI_DIR, 'dialog.html'))
        @dialog.set_on_closed { handle_closed }
        @dialog.show
        @dialog.center
      rescue StandardError
        @dialog = nil
        raise
      end

      def close(save: true)
        persist_preferences if save
        dialog = @dialog
        @dialog = nil
        @closed = true
        dialog.close if dialog
      ensure
        DialogController.session_closed(self)
      end

      private

      # ---------------- 回调注册 ----------------

      def register_callbacks
        @dialog.add_action_callback('dialog_ready') { |_ctx| handle_dialog_ready }
        @dialog.add_action_callback('recompute') { |_ctx, payload| with_payload(payload) { |data| handle_recompute(data) } }
        @dialog.add_action_callback('set_length') { |_ctx, payload| with_payload(payload) { |data| handle_set_length(data) } }
        @dialog.add_action_callback('save_config') { |_ctx, payload| with_payload(payload) { |data| handle_save_config(data) } }
        @dialog.add_action_callback('load_config') { |_ctx, payload| with_payload(payload) { |data| handle_load_config(data) } }
        @dialog.add_action_callback('delete_config') { |_ctx, payload| with_payload(payload) { |data| handle_delete_config(data) } }
        @dialog.add_action_callback('confirm') { |_ctx, payload| with_payload(payload) { |data| handle_confirm(data) } }
        @dialog.add_action_callback('cancel') { |_ctx, _payload| handle_cancel }
      end

      def with_payload(payload)
        data = parse_payload(payload)
        yield data
      rescue JSON::ParserError => e
        warn "[su-door] 面板数据解析失败：#{e.message}"
        send_error(nil, "数据格式错误：#{e.message}")
      rescue StandardError => e
        warn "[su-door] 面板回调失败：#{e.class}: #{e.message}\n#{e.backtrace&.first(8)&.join("\n")}"
        send_error(data.is_a?(Hash) ? data['seq'] : nil, "操作失败：#{e.message}")
      end

      def parse_payload(payload)
        case payload
        when Hash then payload
        when String then payload.strip.empty? ? {} : JSON.parse(payload)
        else {}
        end
      end

      # ---------------- 事件处理 ----------------

      def handle_dialog_ready
        push_state(nil)
      rescue StandardError => e
        warn "[su-door] 初始化面板失败：#{e.class}: #{e.message}"
        send_error(nil, "初始化面板失败：#{e.message}")
      end

      def handle_recompute(data)
        seq = data['seq']
        raw = data['params']
        return send_error(seq, '参数数据无效') unless raw.is_a?(Hash)

        @params = Params.normalize(raw, @space)
        refresh_layout
        push_state(seq)
      end

      def handle_set_length(data)
        seq = data['seq']
        raw = data['params']
        params = raw.is_a?(Hash) ? Params.normalize(raw, @space) : @params.dup
        kind = data['kind'].to_s
        index = data['index'].to_i
        value = data['value']
        notice = nil

        case kind
        when 'col'
          values = Params.redistribute_length(params['col_widths'], index, value, @space[:width_mm].to_f)
          if values
            params['col_widths'] = values
          else
            notice = '列宽需为有效的正数（单位 mm，至少保留 1 mm）'
          end
        when 'row'
          target = @space[:height_mm].to_f - params['blank_top'].to_f - params['blank_bottom'].to_f
          values = Params.redistribute_length(params['row_heights'], index, value, target)
          if values
            params['row_heights'] = values
          else
            notice = '行高需为有效的正数（单位 mm）；上留空与下留空之和必须小于画板总高'
          end
        else
          notice = '未知的尺寸调整类型'
        end

        @params = Params.normalize(params, @space)
        refresh_layout
        push_state(seq, notice: notice, notice_kind: notice ? 'error' : nil)
      end

      def handle_save_config(data)
        seq = data['seq']
        raw = data['params']
        if raw.is_a?(Hash)
          @params = Params.normalize(raw, @space)
          refresh_layout
        end

        result = ConfigStore.save_config(data['name'], Params.preferences(@params))
        if result[:ok]
          push_state(seq, notice: "已保存配置「#{result[:name]}」", notice_kind: 'success', config_selected: result[:name])
        else
          push_state(seq, notice: result[:error].to_s, notice_kind: 'error', config_selected: nil)
        end
      end

      def handle_load_config(data)
        seq = data['seq']
        name = data['name'].to_s
        clean_name = ConfigStore.normalize_name(name)
        prefs = ConfigStore.load_config(clean_name)
        unless prefs.is_a?(Hash)
          push_state(seq, notice: "未找到配置「#{clean_name}」", notice_kind: 'error')
          return
        end

        raw = data['params']
        current = raw.is_a?(Hash) ? Params.normalize(raw, @space) : @params
        @params = Params.build(
          @space,
          prefs: prefs,
          cabinet_name: current['cabinet_name'].to_s,
          flip_normal: current['flip_normal'] == true
        )
        refresh_layout
        push_state(
          seq,
          notice: "已载入配置「#{clean_name}」，开门方向已恢复默认交替",
          notice_kind: 'success',
          config_selected: clean_name
        )
      end

      def handle_delete_config(data)
        seq = data['seq']
        clean_name = ConfigStore.normalize_name(data['name'])
        if clean_name.empty?
          push_state(seq, notice: '请先选择要删除的配置', notice_kind: 'error')
          return
        end

        result = ConfigStore.delete_config(clean_name)
        if result[:ok]
          push_state(seq, notice: "已删除配置「#{clean_name}」", notice_kind: 'success', config_selected: nil)
        else
          push_state(seq, notice: result[:error].to_s, notice_kind: 'error')
        end
      end

      def handle_confirm(data)
        seq = data['seq']
        return if @generating

        raw = data['params']
        return send_error(seq, '参数数据无效') unless raw.is_a?(Hash)

        @generating = true
        @params = Params.normalize(raw, @space)
        refresh_layout
        unless @layout[:ok]
          @generating = false
          push_state(seq, notice: '请先修正参数错误后再生成', notice_kind: 'error')
          return
        end

        oriented_space = @params['flip_normal'] ? PickGeometry.flip(@space) : @space.dup
        model = Sketchup.active_model
        result = Builder.build(model, oriented_space, @params, @layout)

        unless result[:ok]
          @generating = false
          push_state(seq, notice: (result[:error] || '生成失败').to_s, notice_kind: 'error')
          return
        end

        persist_preferences(force: true)
        @generating = false
        emit_status(result)
        close(save: false)
      rescue StandardError
        @generating = false
        raise
      end

      def handle_cancel
        close(save: true)
      end

      def handle_closed
        persist_preferences unless @generating
        @dialog = nil
        @closed = true
        DialogController.session_closed(self)
      end

      def emit_status(result)
        counts = result[:counts] || {}
        text = "su-door：已生成「#{result[:name]}」——门板 #{counts[:doors].to_i} 扇、" \
               "立板 #{counts[:dividers].to_i} 段、层板 #{counts[:shelves].to_i} 段（Ctrl+Z 可撤销）"
        Sketchup.set_status_text(text)
      rescue StandardError => e
        warn "[su-door] 更新状态栏失败：#{e.message}"
      end

      # ---------------- 数据与脚本推送 ----------------

      def refresh_layout
        @layout = Layout.compute(@space, @params)
      end

      def load_last_preferences
        prefs = ConfigStore.load_last_preferences
        prefs.is_a?(Hash) ? prefs : {}
      rescue StandardError => e
        warn "[su-door] 读取上次参数失败：#{e.message}"
        {}
      end

      def persist_preferences(force: false)
        return if @saved_on_close
        return unless force || @layout[:ok]

        prefs = Params.preferences(@params)
        ConfigStore.save_last_preferences(prefs)
        @saved_on_close = true
      rescue StandardError => e
        warn "[su-door] 保存上次参数失败：#{e.message}"
      end

      def state_payload(seq = nil, notice: nil, notice_kind: nil, config_selected: nil)
        {
          seq: seq,
          space: space_payload,
          params: @params,
          layout: @layout,
          configs: safe_config_names,
          config_selected: config_selected,
          notice: notice,
          notice_kind: notice_kind,
          app: {
            version: VERSION,
            max_grid: Params::MAX_GRID,
            default_depth: Params::DEFAULT_DEPTH
          }
        }
      end

      def space_payload
        detected_forward = @space[:depth_forward_mm]
        detected_reverse = @space[:depth_reverse_mm]
        {
          width_mm: SuDoor.round_mm(@space[:width_mm], 3),
          height_mm: SuDoor.round_mm(@space[:height_mm], 3),
          mode: @space[:mode].to_s,
          mode_label: MODE_LABELS[@space[:mode].to_sym] || '画板',
          n: vector_components(@space[:n]),
          u: vector_components(@space[:u]),
          v: vector_components(@space[:v]),
          corners_mm: PickGeometry.corners_of(@space).map { |pt| point_mm(pt) },
          depth_forward_mm: detected_forward,
          depth_reverse_mm: detected_reverse,
          default_depth_forward_mm: detected_forward&.to_f&.positive? ? detected_forward.to_f : Params::DEFAULT_DEPTH,
          default_depth_reverse_mm: detected_reverse&.to_f&.positive? ? detected_reverse.to_f : Params::DEFAULT_DEPTH
        }
      end

      def safe_config_names
        ConfigStore.config_names
      rescue StandardError => e
        warn "[su-door] 读取配置列表失败：#{e.message}"
        []
      end

      def vector_components(vector)
        return [0.0, 0.0, 0.0] unless vector

        [vector.x.round(6), vector.y.round(6), vector.z.round(6)]
      end

      def point_mm(point)
        [
          SuDoor.round_mm(point.x * SuDoor::MM_PER_INCH, 3),
          SuDoor.round_mm(point.y * SuDoor::MM_PER_INCH, 3),
          SuDoor.round_mm(point.z * SuDoor::MM_PER_INCH, 3)
        ]
      end

      def push_state(seq = nil, notice: nil, notice_kind: nil, config_selected: nil)
        payload = state_payload(seq, notice: notice, notice_kind: notice_kind, config_selected: config_selected)
        send_script('on_state', payload)
      end

      def send_error(seq, message)
        send_script('on_error', { seq: seq, message: message.to_s })
      end

      def send_script(function_name, payload)
        dialog = @dialog
        return unless dialog

        script = "window.SuDoor && window.SuDoor.#{function_name}(#{JSON.generate(payload)});"
        dialog.execute_script(script)
      rescue StandardError => e
        warn "[su-door] 向面板发送数据失败：#{e.class}: #{e.message}"
      end
    end
  end
end

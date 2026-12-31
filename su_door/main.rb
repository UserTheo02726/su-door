# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'version'
require_relative 'host/pick_tool'
require_relative 'host/dialog'

module SuDoor
  # 插件主入口：注册扩展菜单与工具栏，并把三种拾取命令接到 PickTool / DialogController。
  # 只负责 UI 装配，核心逻辑全部分布在独立模块中。
  module Main
    ICON_DIR = File.join(__dir__, 'icons')

    PICK_SPECS = [
      {
        mode: :face,
        icon: 'pick_face',
        label: '选面画板',
        tooltip: '选面画板：单击完整矩形面',
        status: '单击一个完整矩形面作为门板画板区域（非矩形、带孔或变形面会被拒绝）'
      },
      {
        mode: :two_points,
        icon: 'pick_two_points',
        label: '两点画板',
        tooltip: '两点画板：依次单击对角两点',
        status: '依次单击矩形的两个对角点：水平投影距离为宽，沿蓝轴距离为高'
      },
      {
        mode: :three_points,
        icon: 'pick_three_points',
        label: '三点画板',
        tooltip: '三点画板：前两点定底边，第三点定高度',
        status: '前两点确定底边，第三点指向上方：取第三点到基线的垂距为高'
      }
    ].freeze

    class << self
      attr_reader :commands, :toolbar, :submenu

      def setup
        return if @setup

        @commands = {}
        PICK_SPECS.each { |spec| @commands[spec[:mode]] = build_command(spec) }
        @submenu = register_menu
        @toolbar = register_toolbar
        @setup = true
      end

      def setup?
        @setup == true
      end

      def start_pick(mode)
        model = Sketchup.active_model
        return unless model

        return DialogController.current.focus if DialogController.current
        if Reference.shared?(model)
          UI.messagebox('su-door：请先退出共享组件编辑层，再从外部拾取。')
          return false
        end

        tool = PickTool.new(mode)
        @active_tool = tool
        model.select_tool(tool)
        true
      rescue StandardError => e
        warn "[su-door] 启动拾取工具失败：#{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
        UI.messagebox("su-door：启动拾取工具失败：#{e.message}")
        false
      end

      # 供测试与排障使用：当前是否持有活动的拾取工具。
      def active_tool
        @active_tool
      end

      private

      def build_command(spec)
        command = UI::Command.new(spec[:label]) { start_pick(spec[:mode]) }
        command.tooltip = spec[:tooltip]
        command.status_bar_text = spec[:status]
        command.menu_text = spec[:label]
        small = File.join(ICON_DIR, "#{spec[:icon]}_24.png")
        large = File.join(ICON_DIR, "#{spec[:icon]}_32.png")
        command.small_icon = small if File.exist?(small)
        command.large_icon = large if File.exist?(large)
        command
      end

      def register_menu
        menu = UI.menu('Extensions').add_submenu(EXTENSION_NAME)
        PICK_SPECS.each do |spec|
          menu.add_item(@commands.fetch(spec[:mode]))
        end
        menu
      end

      def register_toolbar
        toolbar = UI::Toolbar.new(EXTENSION_NAME)
        PICK_SPECS.each do |spec|
          toolbar.add_item(@commands.fetch(spec[:mode]))
        end
        toolbar.show
        toolbar.restore if toolbar.respond_to?(:restore)
        toolbar
      end
    end
  end
end

SuDoor::Main.setup unless SuDoor::Main.setup?

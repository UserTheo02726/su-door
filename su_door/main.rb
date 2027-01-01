# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'version'
require_relative 'host/pick_tool'
require_relative 'host/dialog'

module SuDoor
  module Main
    ICON_DIR = File.join(__dir__, 'icons')
    COMMAND_NAME = 'su-door 柜体门板'

    class << self
      attr_reader :command, :toolbar, :active_tool

      def setup
        return if setup?

        @command = UI::Command.new(COMMAND_NAME) { start_pick }
        @command.tooltip = COMMAND_NAME
        @command.status_bar_text = '拾取矩形面，或按 Tab 切换两点、三点取区'
        @command.small_icon = File.join(ICON_DIR, 'pick_face_24.png')
        @command.large_icon = File.join(ICON_DIR, 'pick_face_32.png')
        UI.menu('Extensions').add_item(@command)
        @toolbar = UI::Toolbar.new(EXTENSION_NAME)
        @toolbar.add_item(@command)
        @toolbar.show
        @toolbar.restore if @toolbar.respond_to?(:restore)
      end

      def setup?
        !@toolbar.nil?
      end

      def start_pick
        model = Sketchup.active_model
        return unless model
        return DialogController.current.focus if DialogController.current

        if Reference.shared?(model)
          UI.messagebox('su-door：请先退出共享组件编辑层，再从外部拾取。')
          return false
        end

        region = preselected_region(model)
        return DialogController.open_for_space(region) if region

        @active_tool = PickTool.new(:face)
        model.select_tool(@active_tool)
        true
      rescue StandardError => e
        warn "[su-door] 启动拾取工具失败：#{e.class}: #{e.message}"
        UI.messagebox("su-door：启动拾取工具失败，#{e.message}")
        false
      end

      def preselected_region(model)
        selection = model.selection
        return unless selection.size == 1 && selection.first.is_a?(Sketchup::Face)

        face = selection.first
        camera = model.active_view.camera
        space = PickGeometry.space_from_face(face, camera_up: camera.up, view_direction: camera.direction)
        PickGeometry.region(space, reference_ids: [[face.persistent_id]]) if space[:ok]
      end
    end
  end
end

SuDoor::Main.setup

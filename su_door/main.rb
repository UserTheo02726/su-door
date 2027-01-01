# frozen_string_literal: true

require 'sketchup.rb'
require_relative 'version'
require_relative 'host/pick_tool'
require_relative 'host/dialog'
require_relative 'host/swing_overlay'

module SuDoor
  module Main
    ICON_DIR = File.join(__dir__, 'icons')
    COMMAND_NAME = 'su-door 柜体门板'

    if defined?(Sketchup::AppObserver)
      class OverlayObserver < Sketchup::AppObserver
        def expectsStartupModelNotifications
          true
        end

        def onNewModel(model)
          SuDoor::Main.register_overlay_for(model)
        end

        def onOpenModel(model)
          SuDoor::Main.register_overlay_for(model)
        end
      end
    end

    class << self
      attr_reader :command, :toolbar

      def setup
        setup_overlays
        return if setup?

        @command = UI::Command.new(COMMAND_NAME) { start_pick }
        @command.tooltip = COMMAND_NAME
        @command.status_bar_text = '拾取矩形面，或按 Tab 切换两点、三点取区'
        @command.small_icon = File.join(ICON_DIR, 'logo_24.png')
        @command.large_icon = File.join(ICON_DIR, 'logo_32.png')
        UI.menu('Extensions').add_item(@command)
        @toolbar = UI::Toolbar.new(EXTENSION_NAME)
        @toolbar.add_item(@command)
        @toolbar.show
        @toolbar.restore if @toolbar.respond_to?(:restore)
      end

      def setup_overlays
        register_overlay_for(Sketchup.active_model) if Sketchup.respond_to?(:active_model)
        return if @overlay_observer
        return unless defined?(OverlayObserver) && Sketchup.respond_to?(:add_observer)

        @overlay_observer = OverlayObserver.new
        Sketchup.add_observer(@overlay_observer)
      rescue StandardError => e
        warn "[su-door] 注册门板开向叠加层生命周期失败：#{e.class}: #{e.message}"
      end

      def register_overlay_for(model)
        return nil unless defined?(SwingOverlay) && SwingOverlay.supported?
        return nil unless model && model.respond_to?(:overlays)

        overlays = model.overlays
        return nil unless overlays && overlays.respond_to?(:add)

        existing = existing_overlay(overlays)
        return existing if existing

        overlay = SwingOverlay.new
        overlays.add(overlay)
        overlay.enabled = true if overlay.respond_to?(:enabled=)
        overlay
      rescue StandardError => e
        warn "[su-door] 注册门板开向叠加层失败：#{e.class}: #{e.message}"
        nil
      end

      def existing_overlay(overlays)
        return nil unless overlays.respond_to?(:each)

        overlays.each do |overlay|
          return overlay if overlay.respond_to?(:id) && overlay.id == SwingOverlay::OVERLAY_ID
        end
        nil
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

        DialogController.open_for_space(preselected_region(model))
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

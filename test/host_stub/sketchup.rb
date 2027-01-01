# frozen_string_literal: true

# 仅由独立进程 run_host.rb 加载。记录工具切换和事务边界，不模拟 SketchUp 几何内核。
module Sketchup
  class ModelObserver; end
  Color = Struct.new(:red, :green, :blue)

  class Model
    attr_reader :active_tool, :operations, :entities, :layers, :materials

    def initialize
      @operations = []
      @entities = []
      @layers = []
      @materials = []
    end

    def valid? = true
    def active_path = nil
    def edit_transform = []
    def add_observer(_observer) = true
    def remove_observer(_observer) = true
    def active_view = self
    def tools = self
    def invalidate = nil
    def active_entities = entities

    def select_tool(tool)
      @active_tool&.deactivate(self)
      @active_tool = tool
      tool&.activate
    end

    def start_operation(_name, _disable_ui)
      @operations << :start
    end

    def commit_operation
      @operations << :commit
    end

    def abort_operation
      @operations << :abort
    end
  end

  def self.active_model
    @model ||= Model.new
  end

  def self.set_status_text(_text); end
end

module Geom
  Vector3d = Struct.new(:x, :y, :z)
end

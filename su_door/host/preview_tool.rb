# frozen_string_literal: true

require_relative 'builder'

module SuDoor
  # 每次有效编辑只构建一次线段。相机移动期间 draw 只重绘缓存，不访问模型实体。
  class PreviewTool
    def initialize(model, &on_cancel)
      @model = model
      @on_cancel = on_cancel
      @closed = false
    end

    def activate
      Sketchup.active_model&.active_view&.invalidate
    end

    def update(session, activate: true)
      return if @closed
      return unless @model && @model.valid? && Sketchup.active_model == @model

      state = session.state
      if @revision != state['revision']
        @outline = []
        @marks = []
        @bounds = Geom::BoundingBox.new
        if state['layout']
          frame = Builder.world_transformation(state['region'])
          Builder.plan(session).each { |door| append(frame, door) }
        end
        @revision = state['revision']
      end
      schedule_select_tool(self) if activate
      Sketchup.active_model&.active_view&.invalidate
    end

    def close
      @closed = true
      @on_cancel = nil
      @outline = @marks = nil
      @bounds = Geom::BoundingBox.new
      return unless @model && @model.valid?

      schedule_select_tool(nil)
      @model.active_view.invalidate
    end

    def onCancel(reason, _view)
      @on_cancel&.call if reason.zero?
    end

    def resume(view)
      @on_cancel ? view.invalidate : close
    end

    def deactivate(_view)
      # 工具切换期间不在此回调内重绘或再次切换，避免 C++ 侧重入。
      nil
    end

    def getExtents
      @bounds
    end

    def draw(view)
      begin
        return if @closed || !view

        if valid_line_points?(@outline)
          view.line_width = 2
          view.line_stipple = ''
          view.drawing_color = [24, 132, 132]
          view.draw(GL_LINES, @outline)
        end
        if valid_line_points?(@marks)
          view.line_width = 1
          view.drawing_color = [0, 0, 0]
          view.line_stipple = '-'
          view.draw(GL_LINES, @marks)
        end
        view.line_stipple = ''
      rescue StandardError => e
        warn "[su-door] 预览绘制失败：#{e.class}: #{e.message}"
      end
    end

    private

    def schedule_select_tool(tool)
      model = @model
      run = proc do
        next if @closed && !tool.nil?
        next unless model && model.valid? && Sketchup.active_model == model

        if tool.nil?
          next unless model.respond_to?(:tools) && model.tools
          next unless model.tools.active_tool.equal?(self)

          model.select_tool(nil)
        else
          model.select_tool(tool)
        end
        model.active_view.invalidate if model.respond_to?(:active_view) && model.active_view
      end
      if defined?(UI) && UI.respond_to?(:start_timer)
        UI.start_timer(0.0, false) { run.call }
      else
        run.call
      end
    end

    def valid_line_points?(points)
      return false unless points.is_a?(Array)
      return false if points.empty? || points.length.odd?

      points.all? do |point|
        point.is_a?(Geom::Point3d) &&
          [point.x, point.y, point.z].all? { |value| value.is_a?(Numeric) && value.finite? }
      end
    end

    def append(frame, door)
      transform = Builder.placement(frame, door)
      back, front = [0, door['thickness_mm']].map do |z|
        corners = Builder.corners(door, z).map { |point| Geom::Point3d.new(point).transform(transform) }
        @bounds.add(corners)
        corners.each_index { |i| @outline.push(corners[i - 1], corners[i]) }
        corners
      end
      back.each_index { |i| @outline.push(back[i], front[i]) }
      marks = Builder.mark_points(door)
      return unless marks.is_a?(Array) && marks.length == 3 && marks.all? { |point| point.is_a?(Geom::Point3d) }

      points = marks.map { |point| point.transform(transform) }
      @marks.push(*points.values_at(0, 1, 1, 2))
    end
  end
end

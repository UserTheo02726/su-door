# frozen_string_literal: true

require_relative 'builder'

module SuDoor
  # 每次有效编辑只构建一次线段。相机移动期间 draw 只重绘缓存，不访问模型实体。
  class PreviewTool
    def initialize(model, &on_cancel)
      @model = model
      @on_cancel = on_cancel
    end

    def update(session)
      return unless @model.valid? && Sketchup.active_model == @model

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
      @model.select_tool(self) unless @model.tools.active_tool.equal?(self)
      @model.active_view.invalidate
    end

    def close
      @on_cancel = nil
      @outline = @marks = nil
      @bounds = Geom::BoundingBox.new
      return unless @model.valid?

      @model.select_tool(nil) if @model.tools.active_tool.equal?(self)
      @model.active_view.invalidate
    end

    def onCancel(reason, _view)
      @on_cancel&.call if reason.zero?
    end

    def resume(view)
      @on_cancel ? view.invalidate : close
    end

    def deactivate(view)
      view.invalidate
    end

    def getExtents
      @bounds
    end

    def draw(view)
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
    end

    private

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

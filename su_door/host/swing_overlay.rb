# frozen_string_literal: true

module SuDoor
  module SwingOverlayGeometry
    DICT = 'su-door'
    SWING_ATTRIBUTE = 'swing'
    SWINGS = %w[left right up down].freeze
    OVERLAY_ID = 'su_door.swing_overlay'

    module_function

    def points_for(swing, bounds, transformation = nil)
      points = local_points(swing, bounds)
      return [] if points.empty?

      if transformation
        points.map { |point| point.transform(transformation) }
      else
        points
      end
    end

    def local_points(swing, bounds)
      return [] unless bounds

      min = bounds.min
      max = bounds.max
      min_x = min.x
      max_x = max.x
      min_y = min.y
      max_y = max.y
      z = max.z
      mid_x = (min_x + max_x) / 2.0
      mid_y = (min_y + max_y) / 2.0

      case swing.to_s
      when 'left'
        vertex = Geom::Point3d.new(min_x, mid_y, z)
        [vertex, Geom::Point3d.new(max_x, max_y, z),
         vertex, Geom::Point3d.new(max_x, min_y, z)]
      when 'right'
        vertex = Geom::Point3d.new(max_x, mid_y, z)
        [vertex, Geom::Point3d.new(min_x, max_y, z),
         vertex, Geom::Point3d.new(min_x, min_y, z)]
      when 'up'
        vertex = Geom::Point3d.new(mid_x, max_y, z)
        [vertex, Geom::Point3d.new(min_x, min_y, z),
         vertex, Geom::Point3d.new(max_x, min_y, z)]
      when 'down'
        vertex = Geom::Point3d.new(mid_x, min_y, z)
        [vertex, Geom::Point3d.new(min_x, max_y, z),
         vertex, Geom::Point3d.new(max_x, max_y, z)]
      else
        []
      end
    end
  end

  if defined?(Sketchup::Overlay)
    class SwingOverlay < Sketchup::Overlay
      OVERLAY_ID = SwingOverlayGeometry::OVERLAY_ID

      def self.supported?
        true
      end

      def self.points_for(swing, bounds, transformation = nil)
        SwingOverlayGeometry.points_for(swing, bounds, transformation)
      end

      def initialize
        super(OVERLAY_ID, '门板开向', description: '实时显示 su-door 平板门开向虚线')
      end

      def draw(view)
        begin
          return unless view

          model = view.model
          return unless model && (!model.respond_to?(:valid?) || model.valid?)

          points = []
          each_visible_door(model.entities, Geom::Transformation.new, points)
          return unless drawable_points?(points)

          view.drawing_color = Sketchup::Color.new(15, 23, 42)
          view.line_width = 2
          view.line_stipple = '-'
          view.draw(GL_LINES, points)
        rescue StandardError => e
          warn "[su-door] 门板开向叠加层绘制失败：#{e.class}: #{e.message}"
        end
      end

      private

      def each_visible_door(entities, parent_transform, points)
        return unless entities && entities.respond_to?(:each)

        entities.each do |entity|
          next unless entity && (entity.is_a?(Sketchup::Group) || entity.is_a?(Sketchup::ComponentInstance))
          next unless visible_entity?(entity)

          transform = parent_transform * entity.transformation
          if entity.is_a?(Sketchup::Group)
            definition = entity.definition
            next unless definition && (!definition.respond_to?(:valid?) || definition.valid?)

            swing = entity.get_attribute(SwingOverlayGeometry::DICT,
                                         SwingOverlayGeometry::SWING_ATTRIBUTE)
            if SwingOverlayGeometry::SWINGS.include?(swing)
              door_points = SwingOverlayGeometry.points_for(swing, definition.bounds, transform)
              points.concat(door_points)
            end
            each_visible_door(entity.entities, transform, points)
          else
            definition = entity.definition
            next unless definition && (!definition.respond_to?(:valid?) || definition.valid?)

            each_visible_door(definition.entities, transform, points)
          end
        end
      end

      def visible_entity?(entity)
        return false unless entity.respond_to?(:valid?) && entity.valid?
        return false if entity.respond_to?(:hidden?) && entity.hidden?

        layer = entity.respond_to?(:layer) ? entity.layer : nil
        return false if layer&.respond_to?(:visible?) && !layer.visible?

        true
      end

      def drawable_points?(points)
        return false if points.empty? || points.length.odd?

        points.all? do |point|
          point.is_a?(Geom::Point3d) &&
            [point.x, point.y, point.z].all? { |value| value.is_a?(Numeric) && value.finite? }
        end
      end
    end
  else
    class SwingOverlay
      OVERLAY_ID = SwingOverlayGeometry::OVERLAY_ID

      def self.supported?
        false
      end

      def self.points_for(swing, bounds, transformation = nil)
        SwingOverlayGeometry.points_for(swing, bounds, transformation)
      end
    end
  end
end

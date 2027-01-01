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

    def world_points(model)
      return [] unless model

      active_path = model.respond_to?(:active_path) ? Array(model.active_path) : []
      active_leaf = active_path.last
      edit_transform = model.respond_to?(:edit_transform) ? model.edit_transform : nil
      points = []
      collect_visible(model.entities, nil, points, active_path, active_leaf, edit_transform)
      points
    rescue StandardError
      []
    end

    def collect_visible(entities, parent_transform, points, active_path, active_leaf, edit_transform)
      return unless entities && entities.respond_to?(:each)

      entities.each do |entity|
        next unless entity && (group_entity?(entity) || component_entity?(entity))
        next unless visible_entity?(entity)

        if group_entity?(entity) && active_leaf && entity.equal?(active_leaf)
          swing = swing_for(entity)
          if SWINGS.include?(swing)
            append_active_door(entity, swing, points, edit_transform)
            next
          end
          collect_visible(entity.entities, parent_transform, points, active_path, active_leaf, edit_transform)
          next
        end

        if active_path.any? { |node| node.equal?(entity) }
          child_entities = group_entity?(entity) ? entity.entities : entity.definition.entities
          collect_visible(child_entities, parent_transform, points, active_path, active_leaf, edit_transform)
          next
        end

        transform = combine_transform(parent_transform, entity.transformation)
        if group_entity?(entity)
          definition = entity.definition
          next unless valid_definition?(definition)

          swing = swing_for(entity)
          if SWINGS.include?(swing)
            points.concat(points_for(swing, definition.bounds, transform))
          end
          collect_visible(entity.entities, transform, points, active_path, active_leaf, edit_transform)
        else
          definition = entity.definition
          next unless valid_definition?(definition)

          collect_visible(definition.entities, transform, points, active_path, active_leaf, edit_transform)
        end
      end
    end

    def append_active_door(group, swing, points, edit_transform)
      bounds = local_bounds_from_edges(group, edit_transform)
      return unless bounds

      door_points = points_for(swing, bounds, edit_transform)
      points.concat(door_points)
    end

    def local_bounds_from_edges(group, edit_transform)
      bounds = Geom::BoundingBox.new
      inverse = edit_transform.respond_to?(:inverse) ? edit_transform.inverse : nil
      entities = group.respond_to?(:entities) ? group.entities : nil
      return nil unless entities && entities.respond_to?(:each)

      entities.each do |entity|
        next unless entity && edge_entity?(entity)
        next if entity.respond_to?(:valid?) && !entity.valid?

        vertices = entity.respond_to?(:vertices) ? entity.vertices : nil
        next unless vertices && vertices.respond_to?(:each)

        vertices.each do |vertex|
          next unless vertex
          next if vertex.respond_to?(:valid?) && !vertex.valid?

          point = vertex.respond_to?(:position) ? vertex.position : nil
          next unless point && point.respond_to?(:x) && point.respond_to?(:y) && point.respond_to?(:z)

          point = point.transform(inverse) if inverse
          bounds.add(point)
        end
      end
      return nil if bounds.respond_to?(:empty?) && bounds.empty?

      bounds
    rescue StandardError
      nil
    end

    def combine_transform(parent_transform, entity_transform)
      return entity_transform if parent_transform.nil?
      return parent_transform if entity_transform.nil?

      parent_transform * entity_transform
    end

    def group_entity?(entity)
      return true if defined?(Sketchup::Group) && entity.is_a?(Sketchup::Group)
      return false if defined?(Sketchup::ComponentInstance) && entity.is_a?(Sketchup::ComponentInstance)

      entity.respond_to?(:entities) && entity.respond_to?(:definition) && entity.respond_to?(:get_attribute)
    end

    def component_entity?(entity)
      return true if defined?(Sketchup::ComponentInstance) && entity.is_a?(Sketchup::ComponentInstance)

      !entity.respond_to?(:entities) && entity.respond_to?(:definition) &&
        entity.respond_to?(:transformation) && entity.respond_to?(:get_attribute)
    end

    def edge_entity?(entity)
      return true if defined?(Sketchup::Edge) && entity.is_a?(Sketchup::Edge)

      entity.respond_to?(:vertices) && entity.respond_to?(:valid?)
    end

    def valid_definition?(definition)
      definition && (!definition.respond_to?(:valid?) || definition.valid?)
    end

    def swing_for(group)
      return nil unless group.respond_to?(:get_attribute)

      group.get_attribute(DICT, SWING_ATTRIBUTE)
    end

    def visible_entity?(entity)
      return false unless entity.respond_to?(:valid?) && entity.valid?
      return false if entity.respond_to?(:hidden?) && entity.hidden?

      layer = entity.respond_to?(:layer) ? entity.layer : nil
      return false if layer&.respond_to?(:visible?) && !layer.visible?

      true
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

      def self.world_points(model)
        SwingOverlayGeometry.world_points(model)
      end

      def initialize
        super(OVERLAY_ID, '门板开向', description: '实时显示 su-door 平板门开向虚线')
      end

      def draw(view)
        begin
          return unless view

          model = view.model
          return unless model && (!model.respond_to?(:valid?) || model.valid?)

          points = SwingOverlayGeometry.world_points(model)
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

      def self.world_points(model)
        SwingOverlayGeometry.world_points(model)
      end
    end
  end
end

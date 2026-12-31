# frozen_string_literal: true

require_relative '../core/params'

module SuDoor
  # 模型引用只存活于宿主。点取缺少稳定引用时，模型编辑后要求重新拾取。
  class Reference < Sketchup::ModelObserver
    def self.shared?(model)
      Array(model.active_path).any? { |instance| instance.definition.count_used_instances > 1 }
    end

    def initialize(model, region)
      @model = model
      @path = Array(model.active_path)
      @transform = model.edit_transform.to_a
      @ids = region.fetch('reference_ids')
      @snapshot = geometry
      @changed = false
      model.add_observer(self)
    end

    def check!
      unless Sketchup.active_model == @model && @model.valid? && Array(@model.active_path) == @path &&
             @model.edit_transform.to_a == @transform
        raise Rejected.new('context', 'region')
      end
      raise Rejected.new('shared', 'region') if Reference.shared?(@model)

      stale = @snapshot ? geometry != @snapshot : @changed
      raise Rejected.new('reference', 'region') if stale
    end

    def onTransactionCommit(_model)
      @changed = true
    end

    alias onTransactionUndo onTransactionCommit
    alias onTransactionRedo onTransactionCommit

    def close
      @model.remove_observer(self) if @model.valid?
    end

    private

    def geometry
      return if @ids.empty? || @ids.any?(&:empty?)

      @ids.map do |path|
        path.map do |id|
          entity = @model.find_entity_by_persistent_id(id)
          case entity
          when Sketchup::Group, Sketchup::ComponentInstance
            entity.transformation.to_a
          when Sketchup::Face
            [entity.loops.size, entity.outer_loop.vertices.map { |vertex| vertex.position.to_a.map(&:to_f) }]
          when Sketchup::Edge
            entity.vertices.map { |vertex| vertex.position.to_a.map(&:to_f) }
          when Sketchup::Vertex
            entity.position.to_a.map(&:to_f)
          else
            return nil
          end
        end
      end
    end
  end
end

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
      @face = region['mode'] == 'face'
      @untracked = !@face && (@ids.empty? || @ids.any?(&:empty?))
      @snapshot = geometry
      @changed = false
      model.add_observer(self) if @untracked
    end

    def check!
      unless Sketchup.active_model == @model && @model.valid?
        raise Rejected.new('context', 'region', message: '请切回拾取时的模型')
      end
      if Reference.shared?(@model)
        raise Rejected.new('shared', 'region', message: '请退出共享组件编辑层后再生成')
      end
      unless Array(@model.active_path) == @path && @model.edit_transform.to_a == @transform
        raise Rejected.new('context', 'region', message: '编辑层已改变，请重新拾取')
      end

      stale = @untracked ? @changed : !@snapshot || geometry != @snapshot
      raise Rejected.new('reference', 'region', message: '参考已失效，请重新拾取') if stale
    end

    def onTransactionCommit(_model)
      @changed = true
    end

    alias onTransactionUndo onTransactionCommit
    alias onTransactionRedo onTransactionCommit

    def close
      @model.remove_observer(self) if @untracked && @model.valid?
    end

    private

    def geometry
      return if @ids.empty? || @ids.any?(&:empty?)

      @ids.map do |path|
        path.map do |id|
          entity = @model.find_entity_by_persistent_id(id)
          return nil unless entity&.valid?
          return nil if @face && id == path.last && !entity.is_a?(Sketchup::Face)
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

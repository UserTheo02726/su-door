# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/host/swing_overlay'

unless defined?(Geom::Point3d)
  module Geom
    class Point3d
      attr_reader :x, :y, :z

      def initialize(x, y, z)
        @x = x.to_f
        @y = y.to_f
        @z = z.to_f
      end

      def transform(transformation)
        transformation.apply_point(self)
      end
    end
  end
end

unless defined?(Geom::Transformation)
  class OfflineScaleTransform
    def initialize(sx, sy, sz, tx, ty, tz)
      @sx = sx
      @sy = sy
      @sz = sz
      @tx = tx
      @ty = ty
      @tz = tz
    end

    def apply_point(point)
      Geom::Point3d.new(point.x * @sx + @tx, point.y * @sy + @ty, point.z * @sz + @tz)
    end
  end
end

unless defined?(Geom::BoundingBox)
  module Geom
    class BoundingBox
      def initialize
        @points = []
      end

      def add(points)
        Array(points).each { |point| @points << point }
        self
      end

      def empty?
        @points.empty?
      end

      def min
        Geom::Point3d.new(@points.map(&:x).min, @points.map(&:y).min, @points.map(&:z).min)
      end

      def max
        Geom::Point3d.new(@points.map(&:x).max, @points.map(&:y).max, @points.map(&:z).max)
      end
    end
  end
end

class OfflineAffine
  def initialize(sx, sy, sz, tx, ty, tz)
    @sx = sx
    @sy = sy
    @sz = sz
    @tx = tx
    @ty = ty
    @tz = tz
  end

  def apply_point(point)
    Geom::Point3d.new(point.x * @sx + @tx, point.y * @sy + @ty, point.z * @sz + @tz)
  end

  def inverse
    OfflineAffine.new(1.0 / @sx, 1.0 / @sy, 1.0 / @sz, -@tx / @sx, -@ty / @sy, -@tz / @sz)
  end

  def *(other)
    OfflineComposedTransform.new(self, other)
  end
end

class OfflineComposedTransform
  def initialize(left, right)
    @left = left
    @right = right
  end

  def apply_point(point)
    @left.apply_point(@right.apply_point(point))
  end

  def inverse
    @right.inverse * @left.inverse
  end
end

def affine_transform(tx, ty, tz)
  if defined?(Geom::Transformation)
    Geom::Transformation.translation([tx, ty, tz])
  else
    OfflineAffine.new(1.0, 1.0, 1.0, tx, ty, tz)
  end
end

def compose_transform(left, right)
  left * right
end

class FakeSwingVertex
  attr_reader :position

  def initialize(position)
    @position = position
  end

  def valid?
    true
  end
end

class FakeSwingEdge
  attr_reader :vertices

  def initialize(vertices)
    @vertices = vertices
  end

  def valid?
    true
  end
end

FakeSwingDefinition = Struct.new(:bounds, :entities, :valid_flag) do
  def valid?
    valid_flag != false
  end
end

class FakeSwingGroup
  attr_accessor :transformation

  def initialize(transformation: nil, bounds: nil, children: [], edges: [], swing: nil)
    @transformation = transformation
    @bounds = bounds
    @children = children
    @edges = edges
    @swing = swing
  end

  def entities
    @children + @edges
  end

  def definition
    FakeSwingDefinition.new(@bounds, entities, true)
  end

  def get_attribute(dict, key)
    dict == 'su-door' && key == 'swing' ? @swing : nil
  end

  def valid?
    true
  end

  def hidden?
    false
  end

  def layer
    nil
  end
end

FakeSwingModel = Struct.new(:entities, :active_path, :edit_transform) do
  def valid?
    true
  end
end

SWING_BOUNDS = Struct.new(:min, :max)

def swing_bounds(width, height, thickness)
  SWING_BOUNDS.new(Geom::Point3d.new(0.0, 0.0, 0.0), Geom::Point3d.new(width, height, thickness))
end

def swing_transform(sx, sy, sz, tx, ty, tz)
  if defined?(Geom::Transformation)
    Geom::Transformation.translation([tx, ty, tz]) * Geom::Transformation.scaling(sx, sy, sz)
  else
    OfflineScaleTransform.new(sx, sy, sz, tx, ty, tz)
  end
end

def assert_swing_points(actual, expected)
  T.assert_equal(expected.size, actual.size)
  actual.zip(expected).each do |point, (x, y, z)|
    T.assert(point.is_a?(Geom::Point3d))
    T.assert_in_delta(x, point.x, 1e-9)
    T.assert_in_delta(y, point.y, 1e-9)
    T.assert_in_delta(z, point.z, 1e-9)
  end
end

def assert_same_points(actual, expected)
  T.assert_equal(expected.size, actual.size)
  actual.zip(expected).each do |point, expected_point|
    T.assert(point.is_a?(Geom::Point3d))
    T.assert(expected_point.is_a?(Geom::Point3d))
    T.assert_in_delta(expected_point.x, point.x, 1e-9)
    T.assert_in_delta(expected_point.y, point.y, 1e-9)
    T.assert_in_delta(expected_point.z, point.z, 1e-9)
  end
end

T.test('开向叠加层：四向虚线几何位于门板正面 max.z') do
  bounds = swing_bounds(100.0, 200.0, 18.0)
  expected = {
    'left' => [
      [0.0, 100.0, 18.0], [100.0, 200.0, 18.0],
      [0.0, 100.0, 18.0], [100.0, 0.0, 18.0]
    ],
    'right' => [
      [100.0, 100.0, 18.0], [0.0, 200.0, 18.0],
      [100.0, 100.0, 18.0], [0.0, 0.0, 18.0]
    ],
    'up' => [
      [50.0, 200.0, 18.0], [0.0, 0.0, 18.0],
      [50.0, 200.0, 18.0], [100.0, 0.0, 18.0]
    ],
    'down' => [
      [50.0, 0.0, 18.0], [0.0, 200.0, 18.0],
      [50.0, 0.0, 18.0], [100.0, 200.0, 18.0]
    ]
  }
  expected.each do |swing, coords|
    assert_swing_points(SuDoor::SwingOverlayGeometry.points_for(swing, bounds), coords)
    assert_swing_points(SuDoor::SwingOverlay.points_for(swing, bounds), coords)
  end
  T.assert_equal([], SuDoor::SwingOverlayGeometry.points_for('unknown', bounds))
end

T.test('开向叠加层：缩放与平移变换后贴合缩放后的正面尺寸') do
  bounds = swing_bounds(100.0, 200.0, 18.0)
  transform = swing_transform(2.0, 0.5, 3.0, 10.0, 20.0, 5.0)
  expected = {
    'left' => [
      [10.0, 70.0, 59.0], [210.0, 120.0, 59.0],
      [10.0, 70.0, 59.0], [210.0, 20.0, 59.0]
    ],
    'right' => [
      [210.0, 70.0, 59.0], [10.0, 120.0, 59.0],
      [210.0, 70.0, 59.0], [10.0, 20.0, 59.0]
    ],
    'up' => [
      [110.0, 120.0, 59.0], [10.0, 20.0, 59.0],
      [110.0, 120.0, 59.0], [210.0, 20.0, 59.0]
    ],
    'down' => [
      [110.0, 20.0, 59.0], [10.0, 120.0, 59.0],
      [110.0, 20.0, 59.0], [210.0, 120.0, 59.0]
    ]
  }
  expected.each do |swing, coords|
    assert_swing_points(SuDoor::SwingOverlayGeometry.points_for(swing, bounds, transform), coords)
  end
end

T.test('开向叠加层：顶层视图按累积变换绘制门板开向') do
  bounds = swing_bounds(100.0, 200.0, 18.0)
  frame = affine_transform(100.0, 200.0, 300.0)
  local = affine_transform(10.0, 20.0, 30.0)
  door = FakeSwingGroup.new(transformation: local, bounds: bounds, swing: 'left')
  outer = FakeSwingGroup.new(transformation: frame, children: [door])
  model = FakeSwingModel.new([outer], [], nil)
  expected = SuDoor::SwingOverlayGeometry.points_for('left', bounds, compose_transform(frame, local))
  assert_same_points(SuDoor::SwingOverlayGeometry.world_points(model), expected)
end

T.test('开向叠加层：进入外层门板组编辑时不重复叠加容器变换') do
  bounds = swing_bounds(100.0, 200.0, 18.0)
  frame = affine_transform(100.0, 200.0, 300.0)
  local = affine_transform(10.0, 20.0, 30.0)
  world = compose_transform(frame, local)
  door = FakeSwingGroup.new(transformation: world, bounds: bounds, swing: 'left')
  outer = FakeSwingGroup.new(transformation: frame, children: [door])
  model = FakeSwingModel.new([outer], [outer], frame)
  expected = SuDoor::SwingOverlayGeometry.points_for('left', bounds, world)
  assert_same_points(SuDoor::SwingOverlayGeometry.world_points(model), expected)
end

T.test('开向叠加层：进入单扇门板组编辑时由边顶点还原局部盒并回到世界坐标') do
  local_bounds = swing_bounds(100.0, 200.0, 18.0)
  edit_transform = affine_transform(250.0, 350.0, 450.0)
  vertices = []
  [local_bounds.min.x, local_bounds.max.x].each do |x|
    [local_bounds.min.y, local_bounds.max.y].each do |y|
      [local_bounds.min.z, local_bounds.max.z].each do |z|
        vertices << FakeSwingVertex.new(Geom::Point3d.new(x, y, z).transform(edit_transform))
      end
    end
  end
  edge = FakeSwingEdge.new(vertices)
  wrong_bounds = swing_bounds(999.0, 999.0, 999.0)
  door = FakeSwingGroup.new(transformation: affine_transform(900.0, 900.0, 900.0),
                            bounds: wrong_bounds, edges: [edge], swing: 'left')
  outer = FakeSwingGroup.new(transformation: affine_transform(1000.0, 1000.0, 1000.0), children: [door])
  model = FakeSwingModel.new([outer], [outer, door], edit_transform)
  expected = SuDoor::SwingOverlayGeometry.points_for('left', local_bounds, edit_transform)
  assert_same_points(SuDoor::SwingOverlayGeometry.world_points(model), expected)
end

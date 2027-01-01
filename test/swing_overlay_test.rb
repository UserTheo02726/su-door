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

# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/space'

T = SuDoorTest unless defined?(T)

# 测试区域远离模板中的示例几何体（20m 外），避免探测射线命中原有模板内容。
FAR_ORIGIN_MM = [20_000.0, 20_000.0, 20_000.0].freeze

def far_group(model)
  group = model.entities.add_group
  group.transformation = Geom::Transformation.translation(
    Geom::Vector3d.new(FAR_ORIGIN_MM[0] / 25.4, FAR_ORIGIN_MM[1] / 25.4, FAR_ORIGIN_MM[2] / 25.4)
  )
  group
end

def far_space(width = 764.0, height = 1084.0)
  T.xy_space(width, height, origin: T.mm_point(*FAR_ORIGIN_MM))
end

T.test('深度探测：封闭盒体沿 -n 探测到 580mm，反方向无命中') do
  T.with_temp_model do |model|
    group = far_group(model)
    T.add_cuboid(group.entities, 0, 0, -580, 764, 1084, 0)
    res = SuDoor::Space.measure(model, far_space)
    T.assert_in_delta(580.0, res[:depth_forward_mm], 0.1)
    T.assert_equal(nil, res[:depth_reverse_mm])
  end
end

T.test('深度探测：只有 550mm 深处的背板时探测为 550mm') do
  T.with_temp_model do |model|
    group = far_group(model)
    # 一块覆盖整个区域的薄板：z ∈ [-560, -550]，沿 -Z 首先命中 z=-550 的板面 → 深 550
    T.add_cuboid(group.entities, -50, -50, -560, 814, 1134, -550)
    res = SuDoor::Space.measure(model, far_space)
    T.assert_in_delta(550.0, res[:depth_forward_mm], 0.1)
    T.assert_equal(nil, res[:depth_reverse_mm])
  end
end

T.test('深度探测：内部有层板阻挡导致取样深度不一致时返回 nil') do
  T.with_temp_model do |model|
    group = far_group(model)
    T.add_cuboid(group.entities, 0, 0, -580, 764, 1084, 0)   # 外壳实心体（背面 580）
    T.add_cuboid(group.entities, -10, 400, -400, 774, 700, -380) # 中部层板挡板遮挡中心取样点
    res = SuDoor::Space.measure(model, far_space)
    T.assert_equal(nil, res[:depth_forward_mm])
    T.assert_equal(nil, res[:depth_reverse_mm])
  end
end

T.test('深度探测：只有少于 4 个取样点命中时返回 nil') do
  T.with_temp_model do |model|
    group = far_group(model)
    # 背板只覆盖左上角区域，命中 1 个取样点
    T.add_cuboid(group.entities, 0, 800, -500, 300, 1084, -480)
    res = SuDoor::Space.measure(model, far_space)
    T.assert_equal(nil, res[:depth_forward_mm])
  end
end

T.test('深度探测：模型为空或深度远小于 1mm 时返回 nil') do
  T.with_temp_model do |model|
    res = SuDoor::Space.measure(model, far_space)
    T.assert_equal(nil, res[:depth_forward_mm])
    T.assert_equal(nil, res[:depth_reverse_mm])

    # 紧贴平面后方 0.2mm 的面对探测无意义，应被忽略
    group = far_group(model)
    T.add_cuboid(group.entities, -50, -50, -0.2, 814, 1134, 0.5)
    res2 = SuDoor::Space.measure(model, far_space)
    T.assert_equal(nil, res2[:depth_forward_mm])
  end
end

T.test('深度探测：反方向（+n）有实体时给出 reverse 深度') do
  T.with_temp_model do |model|
    group = far_group(model)
    T.add_cuboid(group.entities, 0, 0, 0, 764, 1084, 500)
    res = SuDoor::Space.measure(model, far_space)
    T.assert_equal(nil, res[:depth_forward_mm])
    T.assert_in_delta(500.0, res[:depth_reverse_mm], 0.1)
  end
end

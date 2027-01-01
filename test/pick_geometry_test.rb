# frozen_string_literal: true

require_relative 'test_helper'

require_relative '../su_door/host/pick_geometry'

def face_with_transform(model, transform: nil)
  group = model.entities.add_group
  group.transformation = transform if transform
  yield group.entities
  group
end
# ---------------- A 选面 ----------------

T.test('A 选面：水平矩形面 1000×600，区域与原面四角完全重合') do
  T.with_temp_model do |model|
    expected = T.rect_points(0, 0, 1000, 600)
    group = face_with_transform(model) { |ents| ents.add_face(expected) }
    face = group.entities.grep(Sketchup::Face).first
    T.assert(face, '未创建出测试面')
    space = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0), transform: group.transformation)
    T.assert(space[:ok], space[:reason].to_s)
    T.assert_equal(:face, space[:mode])
    T.assert_in_delta(1000.0, space[:width_mm], 0.01)
    T.assert_in_delta(600.0, space[:height_mm], 0.01)
    T.assert(T.v_close?(space[:v], T.vec(0, 1, 0), 1e-6), "v 应取相机上方向 +Y，实际 #{space[:v].inspect}")
    T.assert_in_delta(1.0, space[:n].z.abs, 1e-6, '法线应垂直水平面')
    T.assert(T.v_close?(space[:u].cross(space[:v]), space[:n], 1e-6), '应保持右手系 u × v = n')
    T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(space), expected), '区域四角应与原面四角重合')
  end
end

T.test('A 选面：水平面内旋转 30° 的矩形，区域仍与原面完全重合') do
  T.with_temp_model do |model|
    angle = 30.degrees
    tr = Geom::Transformation.translation(T.vec_mm(300, -200, 100)) *
         Geom::Transformation.rotation(ORIGIN, SuDoor::PickGeometry::Z_AXIS, angle)
    expected = T.rect_points(0, 0, 800, 400).map { |pt| pt.transform(tr) }
    group = face_with_transform(model, transform: tr) { |ents| ents.add_face(T.rect_points(0, 0, 800, 400)) }
    face = group.entities.grep(Sketchup::Face).first
    space = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0), transform: group.transformation)
    T.assert(space[:ok], space[:reason].to_s)
    # “上”方向取最接近相机上方向（+Y）的边，因此宽沿 30° 边=800、高沿 120° 边=400
    T.assert_in_delta(800.0, space[:width_mm], 0.01)
    T.assert_in_delta(400.0, space[:height_mm], 0.01)
    T.assert_in_delta(100.0, space[:origin].z * 25.4, 0.01)
    T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(space), expected), '旋转后区域仍应贴合原面四角')
  end
end

T.test('A 选面：竖直面自动以世界 Z 为“上”，四角位置保持不变') do
  T.with_temp_model do |model|
    expected = [[0, 0, 0], [1000, 0, 0], [1000, 0, 600], [0, 0, 600]].map { |x, y, z| T.mm_point(x, y, z) }
    group = face_with_transform(model) { |ents| ents.add_face(expected) }
    face = group.entities.grep(Sketchup::Face).first
    space = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0), transform: group.transformation)
    T.assert(space[:ok], space[:reason].to_s)
    T.assert_in_delta(1000.0, space[:width_mm], 0.01)
    T.assert_in_delta(600.0, space[:height_mm], 0.01)
    T.assert(T.v_close?(space[:v], T.vec(0, 0, 1), 1e-6), "v 应为 +Z，实际 #{space[:v].inspect}")
    T.assert_in_delta(1.0, space[:n].y.abs, 1e-6, '竖直面法线应沿 Y 轴')
    T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(space), expected), '区域四角应与原面四角重合')
  end
end

T.test('A 选面：面内旋转 30° 的竖直矩形，仍取边方向为“上”并贴合原面') do
  T.with_temp_model do |model|
    # 局部矩形 800×400 位于 XZ 平面，绕 Y 轴（面法线）旋转 30°；长边更接近竖直方向，取为“上”
    tr = Geom::Transformation.rotation(ORIGIN, T.vec(0, 1, 0), 30.degrees)
    local = [[0, 0, 0], [800, 0, 0], [800, 0, 400], [0, 0, 400]].map { |x, y, z| T.mm_point(x, y, z) }
    expected = local.map { |pt| pt.transform(tr) }
    group = face_with_transform(model, transform: tr) { |ents| ents.add_face(local) }
    face = group.entities.grep(Sketchup::Face).first
    space = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0), transform: group.transformation)
    T.assert(space[:ok], space[:reason].to_s)
    T.assert_in_delta(800.0, space[:width_mm], 0.01)
    T.assert_in_delta(400.0, space[:height_mm], 0.01)
    T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(space), expected), '旋转后区域应贴合原面四角')
    T.assert_in_delta(0.0, space[:n].y.abs - 1.0, 1e-6, '面法线仍应沿旋转后的 Y 轴')
  end
end

T.test('A 选面：三角形面被拒绝') do
  T.with_temp_model do |model|
    group = face_with_transform(model) do |ents|
      ents.add_face([[0, 0, 0], [500, 0, 0], [500, 0, 300]].map { |x, y, z| T.mm_point(x, y, z) })
    end
    face = group.entities.grep(Sketchup::Face).first
    res = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0))
    T.assert(!res[:ok])
    T.assert_equal(:face, res[:step])
    T.assert(res[:reason].include?('四边形'), res[:reason].inspect)
  end
end

T.test('A 选面：带孔洞的面被拒绝') do
  T.with_temp_model do |model|
    group = face_with_transform(model) do |ents|
      ents.add_face(T.rect_points(0, 0, 1000, 600))
      inner = ents.add_face(T.rect_points(300, 200, 700, 400))
      inner.erase!
    end
    faces = group.entities.grep(Sketchup::Face)
    T.assert_equal(1, faces.size)
    hole_face = faces.first
    T.assert(hole_face.loops.size > 1, '测试面应包含内环（孔洞）')
    res = SuDoor::PickGeometry.validate_face(hole_face)
    T.assert(!res[:ok])
    T.assert_equal(:face, res[:step])
    T.assert(res[:reason].include?('孔洞'), res[:reason].inspect)
  end
end

T.test('A 选面：变形四边形（非直角）被拒绝') do
  T.with_temp_model do |model|
    group = face_with_transform(model) do |ents|
      # 梯形：四条边四个顶点，但不是矩形。
      ents.add_face([[0, 0, 0], [1000, 0, 0], [800, 0, 600], [0, 0, 600]].map { |x, y, z| T.mm_point(x, y, z) })
    end
    face = group.entities.grep(Sketchup::Face).first
    res = SuDoor::PickGeometry.validate_face(face)
    T.assert(!res[:ok])
    T.assert_equal(:face, res[:step])
    T.assert(res[:reason].include?('矩形'), res[:reason].inspect)
  end
end

T.test('A 选面：组平移/旋转/等比缩放后仍为矩形，按世界坐标计算尺寸') do
  T.with_temp_model do |model|
    tr = Geom::Transformation.translation(T.vec_mm(300, -200, 100)) *
         Geom::Transformation.rotation(ORIGIN, SuDoor::PickGeometry::Z_AXIS, 30.degrees) *
         Geom::Transformation.scaling(2.0)
    expected = T.rect_points(0, 0, 400, 200).map { |pt| pt.transform(tr) }
    group = face_with_transform(model, transform: tr) { |ents| ents.add_face(T.rect_points(0, 0, 400, 200)) }
    face = group.entities.grep(Sketchup::Face).first
    space = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0), transform: group.transformation)
    T.assert(space[:ok], space[:reason].to_s)
    # 局部 400×200，经 30° 旋转与 2 倍等比缩放后世界尺寸为 800×400（边长不变式）
    T.assert_in_delta(800.0, space[:width_mm], 0.05)
    T.assert_in_delta(400.0, space[:height_mm], 0.05)
    T.assert_in_delta(1.0, space[:n].z.abs, 1e-6, '世界法线仍应沿 ±Z')
    T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(space), expected), '区域应与变换后的面重合')
    SuDoor::PickGeometry.corners_of(space).each do |pt|
      T.assert_in_delta(100.0, pt.z * 25.4, 0.05, '旋转只在 XY 平面内，角点 z 应保持 100mm')
    end
  end
end

T.test('A 选面：旋转后叠加非均匀缩放导致非矩形时被拒绝') do
  T.with_temp_model do |model|
    # 正方形先绕 Z 旋转 45°，再沿 X 拉伸 2 倍 → 菱形，四角不再是直角。
    tr = Geom::Transformation.scaling(2.0, 1.0, 1.0) *
         Geom::Transformation.rotation(ORIGIN, SuDoor::PickGeometry::Z_AXIS, 45.degrees)
    group = face_with_transform(model, transform: tr) { |ents| ents.add_face(T.rect_points(0, 0, 500, 500)) }
    face = group.entities.grep(Sketchup::Face).first
    res = SuDoor::PickGeometry.space_from_face(face, camera_up: T.vec(0, 1, 0), transform: group.transformation)
    T.assert(!res[:ok], '变换后应不再为矩形')
    T.assert_equal(:face, res[:step])
    T.assert(res[:reason].include?('矩形'), res[:reason].inspect)
  end
end

T.test('A 选面：nil 或无效面返回提示') do
  res = SuDoor::PickGeometry.validate_face(nil)
  T.assert(!res[:ok])
  T.assert_equal(:face, res[:step])
  T.assert(res[:reason].include?('未选择面'), res[:reason].inspect)
end

# ---------------- B 两点 ----------------

T.test('B 两点：宽=水平投影距离，高=蓝轴距离，底边水平、法线朝向相机') do
  p1 = T.mm_point(100, 200, 100)
  p2 = T.mm_point(600, 600, 900)
  w_expected = Math.hypot(500, 400)
  h_dir = T.vec(500, 400, 0).normalize
  n0 = h_dir.cross(T.vec(0, 0, 1))
  # 相机位于 +n0 一侧，视线方向为 -n0 → 法线取 +n0（朝向相机）
  res = SuDoor::PickGeometry.two_points(p1, p2, view_direction: n0.reverse)
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_equal(:two_points, res[:mode])
  T.assert_in_delta(w_expected, res[:width_mm], 0.01)
  T.assert_in_delta(800.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:v], T.vec(0, 0, 1), 1e-6), '高度方向应为 +Z')
  T.assert(T.v_close?(res[:n], n0, 1e-6), "朝向相机侧时法线应为 +n0，实际 #{res[:n].inspect}")
  T.assert(res[:n].dot(n0.reverse) < -0.999, '法线应与视线方向相反（朝向相机）')
  T.assert(T.v_close?(res[:u], h_dir, 1e-6), 'u 应沿底边水平方向')
  T.assert_in_delta(0.0, res[:u].z, 1e-9)
  T.assert(T.v_close?(res[:origin], p1, 1e-9), '原点应取较低的角点')
  expected = [
    p1,
    SuDoor::PickGeometry.add(p1, SuDoor::PickGeometry.scale(h_dir, w_expected / 25.4)),
    SuDoor::PickGeometry.add(SuDoor::PickGeometry.add(p1, SuDoor::PickGeometry.scale(h_dir, w_expected / 25.4)), T.vec_mm(0, 0, 800)),
    SuDoor::PickGeometry.add(p1, T.vec_mm(0, 0, 800))
  ]
  T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(res), expected), '区域四角应与两点定义的对角矩形一致')

  # 相机在另一侧，视线方向 +n0 → 法线取 -n0，仍朝向相机
  res2 = SuDoor::PickGeometry.two_points(p1, p2, view_direction: n0)
  T.assert(res2[:ok])
  T.assert(T.v_close?(res2[:n], n0.reverse, 1e-6), '法线应取 -n0')
  T.assert_in_delta(res[:width_mm], res2[:width_mm], 1e-9)
  T.assert_in_delta(res[:height_mm], res2[:height_mm], 1e-9)
  T.assert(T.v_close?(res2[:u], h_dir.reverse, 1e-6), '法线翻转时 u 反向保持右手系')
  T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(res), SuDoor::PickGeometry.corners_of(res2)),
           '相机另一侧时区域位置不变，仅正反面翻转')
end

T.test('B 两点：参数顺序颠倒时结果一致') do
  p1 = T.mm_point(600, 600, 900)
  p2 = T.mm_point(100, 200, 100)
  view = T.vec(1, 0, 0)
  a = SuDoor::PickGeometry.two_points(p1, p2, view_direction: view)
  b = SuDoor::PickGeometry.two_points(p2, p1, view_direction: view)
  T.assert(a[:ok] && b[:ok])
  T.assert(T.p_close?(a[:origin], b[:origin]), '原点应一致')
  T.assert(T.v_close?(a[:u], b[:u], 1e-9), 'u 应一致')
  T.assert(T.v_close?(a[:n], b[:n], 1e-9), 'n 应一致')
  T.assert_in_delta(a[:width_mm], b[:width_mm], 1e-9)
  T.assert_in_delta(a[:height_mm], b[:height_mm], 1e-9)
end

T.test('B 两点：两点等高时拒绝并提示重取第二点') do
  res = SuDoor::PickGeometry.two_points(T.mm_point(0, 0, 500), T.mm_point(800, 0, 500), view_direction: T.vec(0, 1, 0))
  T.assert(!res[:ok])
  T.assert_equal(:second_point, res[:step])
  T.assert(res[:reason].include?('等高'), res[:reason].inspect)
end

T.test('B 两点：水平投影重合时拒绝并提示重取第二点') do
  res = SuDoor::PickGeometry.two_points(T.mm_point(100, 100, 0), T.mm_point(100, 100, 800), view_direction: T.vec(0, 1, 0))
  T.assert(!res[:ok])
  T.assert_equal(:second_point, res[:step])
  T.assert(res[:reason].include?('水平投影重合'), res[:reason].inspect)
end

T.test('B 两点：误差小于 0.01mm 视为零宽/零高') do
  res_w = SuDoor::PickGeometry.two_points(T.mm_point(100, 100, 0), T.mm_point(100.005, 100, 800), view_direction: T.vec(0, 1, 0))
  T.assert(!res_w[:ok])
  T.assert_equal(:second_point, res_w[:step])
  res_h = SuDoor::PickGeometry.two_points(T.mm_point(0, 0, 500), T.mm_point(800, 0, 500.005), view_direction: T.vec(0, 1, 0))
  T.assert(!res_h[:ok])
  T.assert_equal(:second_point, res_h[:step])
end

T.test('B 两点：等高且水平两轴均有跨度时生成水平 XY 矩形，法线朝向相机') do
  p1 = T.mm_point(100, 200, 500)
  p2 = T.mm_point(700, 1000, 500)
  res = SuDoor::PickGeometry.two_points(p1, p2, view_direction: T.vec(0, 0, -1))
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_equal(:two_points, res[:mode])
  T.assert_in_delta(600.0, res[:width_mm], 0.01)
  T.assert_in_delta(800.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:u], T.vec(1, 0, 0), 1e-6), '宽度方向应沿红轴 +X')
  T.assert(T.v_close?(res[:v], T.vec(0, 1, 0), 1e-6), '高度方向应沿绿轴 +Y')
  T.assert(T.v_close?(res[:n], T.vec(0, 0, 1), 1e-6), '相机在 +Z 侧时法线应为 +Z')
  T.assert_in_delta(500.0, SuDoor.inch_to_mm(res[:origin].z), 0.01)
  expected = [
    T.mm_point(100, 200, 500), T.mm_point(700, 200, 500),
    T.mm_point(700, 1000, 500), T.mm_point(100, 1000, 500)
  ]
  T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(res), expected))

  below = SuDoor::PickGeometry.two_points(p1, p2, view_direction: T.vec(0, 0, 1))
  T.assert(below[:ok], below[:reason].to_s)
  T.assert(T.v_close?(below[:n], T.vec(0, 0, -1), 1e-6), '相机在 -Z 侧时法线应为 -Z')
  T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(res), SuDoor::PickGeometry.corners_of(below)),
           '两侧观察时水平矩形位置不变，仅正反面翻转')
end

T.test('B 两点：方向键锁平面 XY 将第二点投影到 z=p1.z 并生成水平矩形') do
  p1 = T.mm_point(100, 200, 300)
  raw = T.mm_point(700, 600, 900)
  res = SuDoor::PickGeometry.two_points(p1, raw, view_direction: T.vec(0, 0, -1), plane: :xy)
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_in_delta(600.0, res[:width_mm], 0.01)
  T.assert_in_delta(400.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:n], T.vec(0, 0, 1), 1e-6))
  SuDoor::PickGeometry.corners_of(res).each do |corner|
    T.assert_in_delta(300.0, SuDoor.inch_to_mm(corner.z), 0.01)
  end
  projected = SuDoor::PickGeometry.project_to_plane(p1, raw, :xy)
  T.assert(T.p_close?(projected, T.mm_point(700, 600, 300)))
end

T.test('B 两点：方向键锁平面 XZ 将第二点投影到 y=p1.y 并生成竖直矩形') do
  p1 = T.mm_point(100, 200, 300)
  raw = T.mm_point(700, 900, 800)
  res = SuDoor::PickGeometry.two_points(p1, raw, view_direction: T.vec(0, 1, 0), plane: :xz)
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_in_delta(600.0, res[:width_mm], 0.01)
  T.assert_in_delta(500.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:v], T.vec(0, 0, 1), 1e-6))
  T.assert_in_delta(1.0, res[:n].y.abs, 1e-6)
  SuDoor::PickGeometry.corners_of(res).each do |corner|
    T.assert_in_delta(200.0, SuDoor.inch_to_mm(corner.y), 0.01)
  end
end

T.test('B 两点：方向键锁平面 YZ 将第二点投影到 x=p1.x 并生成竖直矩形') do
  p1 = T.mm_point(100, 200, 300)
  raw = T.mm_point(800, 700, 900)
  res = SuDoor::PickGeometry.two_points(p1, raw, view_direction: T.vec(-1, 0, 0), plane: :yz)
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_in_delta(500.0, res[:width_mm], 0.01)
  T.assert_in_delta(600.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:v], T.vec(0, 0, 1), 1e-6))
  T.assert_in_delta(1.0, res[:n].x.abs, 1e-6)
  SuDoor::PickGeometry.corners_of(res).each do |corner|
    T.assert_in_delta(100.0, SuDoor.inch_to_mm(corner.x), 0.01)
  end
end

T.test('B 两点：锁平面后重合或共线仍拒绝') do
  p1 = T.mm_point(100, 200, 300)
  cases = [
    [:xy, T.mm_point(100, 600, 900), T.vec(0, 0, -1)],
    [:xz, T.mm_point(800, 200, 300), T.vec(0, 1, 0)],
    [:yz, T.mm_point(800, 200, 900), T.vec(-1, 0, 0)]
  ]
  cases.each do |plane, raw, view|
    res = SuDoor::PickGeometry.two_points(p1, raw, view_direction: view, plane: plane)
    T.assert(!res[:ok], "#{plane} 退化情况应被拒绝")
    T.assert_equal(:second_point, res[:step])
    T.assert(res[:reason].include?('共线') || res[:reason].include?('重合'), res[:reason].inspect)
  end
end

# ---------------- C 三点 ----------------

T.test('C 三点：前两点定底边，第三点定高（取到直线的垂距）') do
  p1 = T.mm_point(0, 0, 0)
  p2 = T.mm_point(600, 800, 0)   # 底边长 1000，沿 (0.6, 0.8, 0)
  e1 = T.vec(0.6, 0.8, 0)
  v_dir = T.vec(-0.8, 0.6, 0)    # 底边逆时针 90° 方向
  # 第三点：沿底边方向投影 300mm，垂直方向 600mm
  p3 = T.mm_point(300 * 0.6 + 600 * -0.8, 300 * 0.8 + 600 * 0.6, 0)
  n0 = e1.cross(v_dir) # +Z
  # 相机位于 +n0 一侧，视线方向 -n0 → 法线 +n0
  res = SuDoor::PickGeometry.three_points(p1, p2, p3, view_direction: n0.reverse)
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_equal(:three_points, res[:mode])
  T.assert_in_delta(1000.0, res[:width_mm], 0.01)
  T.assert_in_delta(600.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:u], e1, 1e-6), "u 应沿底边，实际 #{res[:u].inspect}")
  T.assert(T.v_close?(res[:v], v_dir, 1e-6), "v 应指向第三点一侧，实际 #{res[:v].inspect}")
  T.assert(T.v_close?(res[:n], n0, 1e-6), '相机在 +Z 侧时法线应取 +Z')
  T.assert(res[:n].dot(n0.reverse) < -0.999, '法线应朝向相机')
  T.assert(T.v_close?(res[:origin], p1, 1e-9), '原点应为第一个点')

  # 第三点取到底边延长线上方（斜投影）仍按垂距计算；从另一侧观察时法线翻转
  p3b = T.mm_point(-200 * 0.6 + 450 * -0.8, -200 * 0.8 + 450 * 0.6, 0)
  res_b = SuDoor::PickGeometry.three_points(p1, p2, p3b, view_direction: n0)
  T.assert(res_b[:ok], res_b[:reason].to_s)
  T.assert_in_delta(1000.0, res_b[:width_mm], 0.01)
  T.assert_in_delta(450.0, res_b[:height_mm], 0.01)
  T.assert(T.v_close?(res_b[:n], n0.reverse, 1e-6), '相机在 -Z 侧时法线取 -Z')
  # 区域位置不变
  p3c = T.mm_point(300 * 0.6 + 600 * -0.8, 300 * 0.8 + 600 * 0.6, 0)
  res_c = SuDoor::PickGeometry.three_points(p1, p2, p3c, view_direction: n0)
  T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(res), SuDoor::PickGeometry.corners_of(res_c)),
           '两侧观察时区域位置应一致')
  T.assert(T.v_close?(res_c[:origin], p2, 1e-9), '法线翻转后原点移到 p2 以保持 u = v × n')
end

T.test('C 三点：底边为零时拒绝并提示重取第二点') do
  p1 = T.mm_point(100, 100, 100)
  res = SuDoor::PickGeometry.three_points(p1, T.mm_point(100.005, 100, 100), T.mm_point(500, 500, 600), view_direction: T.vec(0, 1, 0))
  T.assert(!res[:ok])
  T.assert_equal(:second_point, res[:step])
  T.assert(res[:reason].include?('底边长度为零'), res[:reason].inspect)
end

T.test('C 三点：三点共线时拒绝并提示重取第三点') do
  p1 = T.mm_point(0, 0, 0)
  p2 = T.mm_point(600, 800, 0)
  p3 = T.mm_point(1200, 1600, 0) # 在延长线上
  res = SuDoor::PickGeometry.three_points(p1, p2, p3, view_direction: T.vec(0, 0, 1))
  T.assert(!res[:ok])
  T.assert_equal(:third_point, res[:step])
  T.assert(res[:reason].include?('三点共线'), res[:reason].inspect)
end

T.test('C 三点：第三点离底边距离小于容差视为共线') do
  p1 = T.mm_point(0, 0, 0)
  p2 = T.mm_point(1000, 0, 0)
  p3 = T.mm_point(500, 0, 0.005)
  res = SuDoor::PickGeometry.three_points(p1, p2, p3, view_direction: T.vec(0, 0, 1))
  T.assert(!res[:ok])
  T.assert_equal(:third_point, res[:step])
end

T.test('C 三点：底边在斜面上时 u 沿底边、v 为面内垂线，宽高为真实长度') do
  # 三维斜底边：p1→p2 = (600, 800, 0) mm；第三点取垂直方向 (0, 0, 500) mm 上方
  p1 = T.mm_point(0, 0, 0)
  p2 = T.mm_point(600, 800, 0)
  p3 = T.mm_point(0, 0, 500)
  res = SuDoor::PickGeometry.three_points(p1, p2, p3, view_direction: T.vec(0, 0, 1))
  T.assert(res[:ok], res[:reason].to_s)
  T.assert_in_delta(1000.0, res[:width_mm], 0.01)
  T.assert_in_delta(500.0, res[:height_mm], 0.01)
  T.assert(T.v_close?(res[:v], T.vec(0, 0, 1), 1e-6), 'v 应指向第三点方向 +Z')
  T.assert(T.v_close?(res[:u].cross(res[:v]), res[:n], 1e-6), '应保持右手系')
  T.assert_in_delta(0.0, res[:u].dot(res[:v]), 1e-9)
  T.assert_in_delta(0.0, res[:n].dot(res[:u]), 1e-9)
  T.assert_in_delta(0.0, res[:n].dot(res[:v]), 1e-9)
end

T.test('序列化取区保留相机定向、正交轴与世界四角') do
  res = SuDoor::PickGeometry.two_points(T.mm_point(0, 0, 0), T.mm_point(800, 600, 1400), view_direction: T.vec(0, 1, 0))
  T.assert(res[:ok], res[:reason].to_s)
  region = SuDoor::PickGeometry.region(res)
  T.assert(!region.key?('flipped'))
  T.assert(T.v_close?(Geom::Vector3d.new(region['n']), res[:n]))
  tf = SuDoor::Builder.world_transformation(region)
  corners = T.rect_points(0, 0, region['width_mm'], region['height_mm']).map { |pt| pt.transform(tf) }
  T.assert(T.same_point_set?(SuDoor::PickGeometry.corners_of(res), corners))
end

T.test('局部坐标到世界坐标：与 corners_of 一致') do
  res = SuDoor::PickGeometry.three_points(
    T.mm_point(100, 200, 300), T.mm_point(1100, 200, 300), T.mm_point(600, 200, 900),
    view_direction: T.vec(0, 1, 0)
  )
  T.assert(res[:ok], res[:reason].to_s)
  w = res[:width_mm]
  h = res[:height_mm]
  corners = SuDoor::PickGeometry.corners_of(res)
  T.assert(T.p_close?(SuDoor::PickGeometry.local_to_world(res, 0, 0, 0), corners[0]))
  T.assert(T.p_close?(SuDoor::PickGeometry.local_to_world(res, w, 0, 0), corners[1]))
  T.assert(T.p_close?(SuDoor::PickGeometry.local_to_world(res, w, h, 0), corners[2]))
  T.assert(T.p_close?(SuDoor::PickGeometry.local_to_world(res, 0, h, 0), corners[3]))
  front = SuDoor::PickGeometry.local_to_world(res, 100, 200, 18)
  delta = SuDoor::PickGeometry.sub(front, SuDoor::PickGeometry.local_to_world(res, 100, 200, 0))
  T.assert(T.v_close?(delta.normalize, res[:n], 1e-6), '局部 +z 应对应法线方向')
  T.assert_in_delta(18.0, delta.length * 25.4, 0.01)
end

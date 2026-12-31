# frozen_string_literal: true

# 轻量测试框架：SketchUp 自带 Ruby 不一定带 minitest，这里用最小实现。
module SuDoorTest
  @passed = 0
  @failed = []
  @lines = []

  class << self
    attr_reader :passed, :failed, :lines
  end

  def self.test(name)
    yield
    @passed += 1
    @lines << "PASS  #{name}"
  rescue StandardError => e
    @failed << { name: name, error: "#{e.class}: #{e.message}", backtrace: (e.backtrace || []).first(8) }
    @lines << "FAIL  #{name}\n      #{e.class}: #{e.message}\n      #{(e.backtrace || []).first(8).join("\n      ")}"
  end

  def self.assert(condition, message = '断言失败')
    raise message unless condition
  end

  def self.assert_equal(expected, actual, message = nil)
    return if expected == actual

    raise(message || "期望 #{expected.inspect}，实际 #{actual.inspect}")
  end

  def self.assert_in_delta(expected, actual, delta = 0.01, message = nil)
    return if (expected - actual).abs <= delta

    raise(message || "期望 #{expected} ±#{delta}，实际 #{actual}")
  end

  def self.assert_raises(klass)
    begin
      yield
    rescue klass => e
      return e
    end
    raise "期望抛出 #{klass}，但没有异常"
  end

  def self.report
    text = @lines.join("\n")
    text += "\n\n合计：通过 #{@passed}，失败 #{@failed.size}"
    text
  end

  # ---- 几何测试辅助 ----
  # 测试同样不依赖 Array#sum（见 su_door/version.rb 的说明）。
  def self.total(values)
    values.inject(0.0) { |acc, value| acc + value.to_f }
  end

  def self.total_by(items)
    items.inject(0.0) { |acc, item| acc + yield(item).to_f }
  end

  def self.mm_point(x_mm, y_mm, z_mm)
    Geom::Point3d.new(x_mm / 25.4, y_mm / 25.4, z_mm / 25.4)
  end

  def self.vec(x, y, z)
    Geom::Vector3d.new(x, y, z)
  end

  def self.vec_mm(x_mm, y_mm, z_mm)
    Geom::Vector3d.new(x_mm / 25.4, y_mm / 25.4, z_mm / 25.4)
  end

  def self.v_close?(a, b, delta = 1e-6)
    (a.x - b.x).abs <= delta && (a.y - b.y).abs <= delta && (a.z - b.z).abs <= delta
  end

  def self.p_close?(a, b, delta_mm = 0.01)
    d = Math.sqrt((a.x - b.x)**2 + (a.y - b.y)**2 + (a.z - b.z)**2) * 25.4
    d <= delta_mm
  end

  def self.layout_space(width = 764.0, height = 1084.0, depth: 580.0)
    {
      width_mm: width,
      height_mm: height,
      depth_forward_mm: depth,
      depth_reverse_mm: nil,
      cabinet_name: '测试柜'
    }
  end

  # 在临时操作中构造几何体，测试结束后整体撤销，避免污染模型。
  def self.with_temp_model
    model = Sketchup.active_model
    model.start_operation('su-door 测试临时几何', true)
    begin
      yield model
    ensure
      model.abort_operation
    end
  end

  def self.rect_points(x0, y0, x1, y1, z = 0.0)
    [[x0, y0, z], [x1, y0, z], [x1, y1, z], [x0, y1, z]].map { |x, y, zz| mm_point(x, y, zz) }
  end

  def self.same_point_set?(pts_a, pts_b, delta_mm: 0.01)
    return false unless pts_a.size == pts_b.size

    used = Array.new(pts_b.size, false)
    pts_a.all? do |a|
      idx = pts_b.each_index.find { |i| !used[i] && p_close?(a, pts_b[i], delta_mm) }
      idx ? used[idx] = true : false
    end
  end

  # 构造竖直矩形区域：位于 XZ 平面（y=0），x∈[0,width]、z∈[0,height]，n=-Y，u=+X，v=+Z。
  def self.frame_space(width = 764.0, height = 1084.0, depth_forward_mm: nil, depth_reverse_mm: nil)
    space = SuDoor::PickGeometry.two_points(
      mm_point(0, 0, 0), mm_point(width, 0, height), view_direction: vec(0, 1, 0)
    )
    space[:depth_forward_mm] = depth_forward_mm
    space[:depth_reverse_mm] = depth_reverse_mm
    space
  end

  # 构造一个水平矩形区域（XY 平面，n=+Z），可指定原点用于远离模板几何体。
  def self.xy_space(width = 764.0, height = 1084.0, origin: nil)
    {
      ok: true,
      mode: :two_points,
      origin: origin || Geom::Point3d.new(0, 0, 0),
      u: Geom::Vector3d.new(1, 0, 0),
      v: Geom::Vector3d.new(0, 1, 0),
      n: Geom::Vector3d.new(0, 0, 1),
      width_mm: width.to_f,
      height_mm: height.to_f,
      depth_forward_mm: nil,
      depth_reverse_mm: nil
    }
  end

  # 在给定局部坐标系中创建长方体实体子组。
  def self.add_cuboid(entities, x0, y0, z0, x1, y1, z1)
    group = entities.add_group
    face = group.entities.add_face(rect_points(x0, y0, x1, y1, z0))
    face.reverse! if face.normal.z.negative?
    face.pushpull((z1 - z0) / 25.4)
    group
  end

  def self.overlay_params(space = layout_space, cols: 3, rows: 2, blank_top: 0.0, blank_bottom: 0.0)
    params = SuDoor::Params.build(
      space,
      prefs: { 'cols' => cols, 'rows' => rows, 'blank_top' => blank_top, 'blank_bottom' => blank_bottom }
    )
    params
  end
end

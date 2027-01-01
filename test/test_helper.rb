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

  def self.region(width = 900.0, height = 720.0)
    {
      'mode' => 'two_points', 'origin_mm' => [0.0, 0.0, 0.0],
      'u' => [1.0, 0.0, 0.0], 'v' => [0.0, 0.0, 1.0], 'n' => [0.0, -1.0, 0.0],
      'width_mm' => width, 'height_mm' => height, 'reference_ids' => []
    }
  end

  def self.set(session, field, value)
    session.apply('type' => 'set', 'field' => field, 'value' => value)
  end

  def self.build(session, builder: SuDoor::Builder)
    reference = SuDoor::Reference.new(Sketchup.active_model, session.state['region'])
    builder.build(session, reference)
  ensure
    reference&.close
  end

  # 只替换本用例的写入器副本，明确在第二扇已建模后注入故障。
  def self.failing_builder
    builder = SuDoor::Builder.dup
    builder.define_singleton_method(:write_attributes) do |group, door, batch|
      raise '第二扇写入失败' if door['label'] == '1-2'

      SuDoor::Builder.write_attributes(group, door, batch)
    end
    builder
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
end

T = SuDoorTest unless defined?(T)

# 内存存储，避免测试触碰用户真实的 SketchUp 首选项（注册表）。
class SuDoorMemoryStore
  def initialize
    @data = {}
  end

  def read(section, key, default)
    bucket = @data[section]
    return default unless bucket && bucket.key?(key)

    bucket[key]
  end

  def write(section, key, value)
    (@data[section] ||= {})[key] = value
  end

  def corrupt(section, key, text)
    (@data[section] ||= {})[key] = text
  end
end

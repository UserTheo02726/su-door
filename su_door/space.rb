# frozen_string_literal: true

require_relative 'version'
require_relative 'pick_geometry'

module SuDoor
  # 根据画板区域向模型内侧发射探测射线，估计柜体深度。
  # 取样点全部命中且深度一致时才采信，否则返回 nil 交由手动值/默认值兜底。
  module Space
    SAMPLE_FRACTIONS = [
      [0.5, 0.5],
      [0.2, 0.2],
      [0.8, 0.2],
      [0.2, 0.8],
      [0.8, 0.8]
    ].freeze
    DEPTH_TOL_MM = 5.0
    MIN_VALID_SAMPLES = 4
    START_OFFSET_MM = 0.05

    module_function

    # 同时探测两个方向的深度：沿 -n（柜内）与沿 +n（反侧）。
    def measure(model, space)
      {
        depth_forward_mm: probe(model, space, -1.0),
        depth_reverse_mm: probe(model, space, 1.0)
      }
    rescue StandardError => e
      # 探测失败不应阻断生成流程：记录警告后按“未探测到”处理，由手动值/默认值兜底。
      warn "[su-door] 深度探测失败：#{e.class}: #{e.message}"
      { depth_forward_mm: nil, depth_reverse_mm: nil }
    end

    # sign = -1 时沿 -n 探测（默认外法线时的柜内方向），sign = +1 时沿 +n 探测。
    def probe(model, space, sign)
      n = space[:n]
      dir = PickGeometry.unit(PickGeometry.scale(n, sign))
      return nil unless dir

      offset = START_OFFSET_MM / SuDoor::MM_PER_INCH
      distances = []
      SAMPLE_FRACTIONS.each do |fx, fy|
        base = PickGeometry.local_to_world(space, space[:width_mm] * fx, space[:height_mm] * fy, 0.0)
        origin = PickGeometry.add(base, PickGeometry.scale(dir, offset))
        hit = model.raytest([origin, dir], true)
        next unless hit && hit[0]

        dist_mm = SuDoor.inch_to_mm(PickGeometry.sub(hit[0], origin).dot(dir))
        distances << dist_mm if dist_mm > 1.0
      end

      return nil if distances.size < MIN_VALID_SAMPLES

      min_d, max_d = distances.minmax
      # 命中深度不一致（例如内部有层板/障碍物）时不采信，避免给出错误默认深度。
      return nil if max_d - min_d > DEPTH_TOL_MM

      median = distances.sort[distances.size / 2]
      (median + START_OFFSET_MM).round(2)
    end
  end
end

# frozen_string_literal: true

require_relative '../version'

module SuDoor
  # 拾取时校验 SketchUp 几何，取区完成后只传递可序列化的坐标系。
  module PickGeometry
    TOL_MM = 0.01
    TOL_IN = TOL_MM / SuDoor::MM_PER_INCH
    ANGLE_COS_TOL = 1e-3

    Z_AXIS = Geom::Vector3d.new(0, 0, 1)
    Y_AXIS = Geom::Vector3d.new(0, 1, 0)

    module_function

    # A 选面：仅接受无孔洞、四边且四角均为直角的矩形面。
    # transform 为面所在坐标系到世界坐标系的变换；角度与长度均按变换后的世界坐标校验，
    # 因此被非均匀缩放成平行四边形的面会被拒绝。
    def validate_face(face, transform = nil)
      return failure(:face, '未选择面，请将鼠标悬停在完整矩形面上再单击') unless face && face.valid?

      loops = face.loops
      if loops.size > 1
        return failure(:face, '所选面存在孔洞或内部环，请选择完整的矩形面')
      end

      outer = face.outer_loop
      vertices = outer.vertices
      edges = outer.edges
      unless vertices.size == 4 && edges.size == 4
        return failure(:face, '所选面不是四边形，请选择完整的矩形面')
      end

      pts = vertices.map(&:position)
      pts = pts.map { |pt| pt.transform(transform) } if transform
      return failure(:face, '所选面存在重合顶点，请重新选择矩形面') if duplicate_points?(pts)

      4.times do |i|
        prev_pt = pts[(i - 1) % 4]
        cur_pt = pts[i]
        next_pt = pts[(i + 1) % 4]
        a = sub(prev_pt, cur_pt)
        b = sub(next_pt, cur_pt)
        return failure(:face, '所选面存在退化边，请重新选择矩形面') if a.length <= TOL_IN || b.length <= TOL_IN

        cos = a.dot(b) / (a.length * b.length)
        if cos.abs > ANGLE_COS_TOL
          return failure(:face, '所选面不是矩形（四角不全是直角或变换后已变形），请重新选择')
        end
      end

      # 用变换后的两条边求垂线，兼容镜像与非均匀缩放。
      normal = unit(sub(pts[1], pts[0]).cross(sub(pts[3], pts[0])))
      reference = transform ? face.normal.transform(transform) : face.normal
      normal = scale(normal, -1.0) if normal && normal.dot(reference).negative?
      return failure(:face, '所选面法线无效，请换一个面或改用两点/三点方式') unless normal

      { ok: true, corners: pts, normal: normal }
    end

    # A 选面：由面生成画板区域。“上”方向取矩形自身边方向中最接近参考方向的边：
    # 非水平面以世界 Z 轴在面内的投影为参考，水平面以相机上方向为参考。
    # 只在矩形自身边方向中选“上”，可保证生成区域与所选面完全重合（即使面在平面内旋转过）。
    def space_from_face(face, camera_up: nil, transform: nil, view_direction: nil)
      checked = validate_face(face, transform)
      return checked unless checked[:ok]

      n = checked[:normal]
      n = scale(n, -1.0) if view_direction && n.dot(view_direction).positive?
      up = pick_edge_up(checked[:corners], n, camera_up)
      return failure(:face, '无法确定该面的“上方”方向，请换一个面或改用两点/三点方式') unless up

      space = frame_with_fixed_normal(:face, checked[:corners], up, n)
      return failure(:face, '无法从所选面构造矩形区域') unless space

      space[:face_plane] = { point: checked[:corners].first, normal: n }
      space
    end

    # 把点投影到经过 first 的锁定平面：xy=水平 XY，xz=竖直 XZ，yz=竖直 YZ。
    def project_to_plane(first, point, plane)
      case normalize_plane(plane)
      when :xy
        Geom::Point3d.new(point.x, point.y, first.z)
      when :xz
        Geom::Point3d.new(point.x, first.y, point.z)
      when :yz
        Geom::Point3d.new(first.x, point.y, point.z)
      else
        point
      end
    end

    # B 两点：自动识别水平 XY 或竖直矩形；plane 可锁定 XY / XZ / YZ 平面。
    # view_direction 为相机视线方向（Camera#direction），默认让门板正面朝向相机。
    def two_points(p1, p2, view_direction:, plane: nil, lock_plane: nil, axis: nil)
      plane = lock_plane if plane.nil?
      plane = axis if plane.nil?
      second = project_to_plane(p1, p2, plane)
      plane_name = normalize_plane(plane)
      dx = second.x - p1.x
      dy = second.y - p1.y
      dz = second.z - p1.z
      w_in = Math.hypot(dx, dy)

      if w_in <= TOL_IN
        reason = plane_name ? '锁定平面上的两点共线或重合，无法形成矩形，请重新点取第二点' : '两点水平投影重合，门板宽度为零，请重新点取第二点'
        return failure(:second_point, reason)
      end

      if dz.abs < 1e-3
        return horizontal_two_points(p1, second, view_direction) if dx.abs > 1e-3 && dy.abs > 1e-3

        reason = plane_name ? '锁定平面上的两点共线或重合，无法形成矩形，请重新点取第二点' : '两点等高，门板高度为零，请重新点取第二点'
        return failure(:second_point, reason)
      end

      low, high = p1.z <= second.z ? [p1, second] : [second, p1]
      h_dir = unit(Geom::Vector3d.new(high.x - low.x, high.y - low.y, 0))
      return failure(:second_point, '两点水平投影重合，门板宽度为零，请重新点取第二点') unless h_dir

      # 底边沿水平投影方向，高度沿蓝轴（取 +Z），平面法线取 h_dir × Z。
      corners = [
        low,
        add(low, scale(h_dir, w_in)),
        add(add(low, scale(h_dir, w_in)), scale(Z_AXIS, dz.abs)),
        add(low, scale(Z_AXIS, dz.abs))
      ]
      n0 = h_dir.cross(Z_AXIS)
      framed = frame_facing_camera(:two_points, corners, Z_AXIS, n0, view_direction)
      framed || failure(:second_point, '无法由两点构造门板区域，请重新点取')
    end

    def horizontal_two_points(p1, p2, view_direction)
      z = p1.z
      min_x, max_x = [p1.x, p2.x].minmax
      min_y, max_y = [p1.y, p2.y].minmax
      corners = [
        Geom::Point3d.new(min_x, min_y, z),
        Geom::Point3d.new(max_x, min_y, z),
        Geom::Point3d.new(max_x, max_y, z),
        Geom::Point3d.new(min_x, max_y, z)
      ]
      framed = frame_facing_camera(:two_points, corners, Y_AXIS, Z_AXIS, view_direction)
      framed || failure(:second_point, '无法由两点构造门板区域，请重新点取')
    end

    def normalize_plane(plane)
      return nil if plane.nil?

      case plane.to_s.downcase
      when 'xy', 'z', 'blue', 'up', 'horizontal' then :xy
      when 'xz', 'y', 'green', 'left' then :xz
      when 'yz', 'x', 'red', 'right' then :yz
      end
    end

    # C 三点：P1→P2 为底边，高为 P3 到直线 P1P2 的垂距，向上方向取 P3 所在侧。
    def three_points(p1, p2, p3, view_direction:)
      base = check_base_edge(p1, p2)
      return base unless base[:ok]

      edge = sub(p2, p1)
      w_in = edge.length
      e1 = unit(edge)
      w_vec = sub(p3, p1)
      along = w_vec.dot(e1)
      perp = sub(w_vec, scale(e1, along))
      h_in = perp.length

      if h_in <= TOL_IN
        return failure(:third_point, '三点共线，无法确定门板高度，请重新点取第三点')
      end

      v_geom = scale(perp, 1.0 / h_in)
      corners = [
        p1,
        p2,
        add(p2, scale(v_geom, h_in)),
        add(p1, scale(v_geom, h_in))
      ]
      n0 = e1.cross(v_geom)
      framed = frame_facing_camera(:three_points, corners, v_geom, n0, view_direction)
      framed || failure(:third_point, '无法由三点构造门板区域，请重新点取第三点')
    end

    # C 三点第一步：校验底边是否为零长度。
    def check_base_edge(p1, p2)
      if sub(p2, p1).length <= TOL_IN
        failure(:second_point, '底边长度为零，请重新点取第二点')
      else
        { ok: true }
      end
    end

    def region(space, reference_ids: [])
      {
        'mode' => space.fetch(:mode).to_s,
        'origin_mm' => space.fetch(:origin).to_a.map { |v| SuDoor.inch_to_mm(v) },
        'u' => space.fetch(:u).to_a.map(&:to_f), 'v' => space.fetch(:v).to_a.map(&:to_f),
        'n' => space.fetch(:n).to_a.map(&:to_f), 'width_mm' => space.fetch(:width_mm),
        'height_mm' => space.fetch(:height_mm), 'reference_ids' => reference_ids
      }
    end

    # 世界坐标下的矩形四个角点（左下、右下、右上、左上）。
    def corners_of(space)
      o = space[:origin]
      u = space[:u]
      v = space[:v]
      w = SuDoor.mm_to_inch(space[:width_mm])
      h = SuDoor.mm_to_inch(space[:height_mm])
      bl = o
      br = add(o, scale(u, w))
      tr = add(br, scale(v, h))
      tl = add(o, scale(v, h))
      [bl, br, tr, tl]
    end

    # 将点按 (u, v, n) 基与原点转换到世界坐标。
    def local_to_world(space, x_mm, y_mm, z_mm)
      o = space[:origin]
      u = space[:u]
      v = space[:v]
      n = space[:n]
      Geom::Point3d.new(
        o.x + (u.x * x_mm + v.x * y_mm + n.x * z_mm) / SuDoor::MM_PER_INCH,
        o.y + (u.y * x_mm + v.y * y_mm + n.y * z_mm) / SuDoor::MM_PER_INCH,
        o.z + (u.z * x_mm + v.z * y_mm + n.z * z_mm) / SuDoor::MM_PER_INCH
      )
    end

    # ---- 内部辅助 ----

    def failure(step, reason)
      { ok: false, step: step, reason: reason }
    end

    def duplicate_points?(pts)
      pts.combination(2).any? { |a, b| sub(a, b).length <= TOL_IN }
    end

    # 在矩形两条边的 4 个带符号方向中，选出最接近参考方向的一条作为“上”（v）。
    # 参考方向：世界 Z 在面内的投影（非水平面）；水平面时依次回退到相机上方向、世界 Y。
    def pick_edge_up(corners, n, camera_up)
      e_a = unit(sub(corners[1], corners[0]))
      e_b = unit(sub(corners[2], corners[1]))
      return nil unless e_a && e_b

      candidates = [e_a, scale(e_a, -1.0), e_b, scale(e_b, -1.0)]
      refs = []
      z_proj = sub_vector(Z_AXIS, scale(n, Z_AXIS.dot(n)))
      if z_proj.length > 1e-6
        refs << unit(z_proj)
      else
        [camera_up, Y_AXIS].each do |candidate|
          next unless candidate

          proj = sub_vector(candidate, scale(n, candidate.dot(n)))
          u = unit(proj)
          refs << u if u
        end
      end
      ref = refs.compact.first
      return candidates.first unless ref

      candidates.max_by { |candidate| candidate.dot(ref) }
    end

    # 固定法线（选面）：u = v × n，保证从正面观察时 x 向右、y 向上。
    def frame_with_fixed_normal(mode, corners, up, normal)
      n = unit(normal)
      return nil unless n

      projected = sub_vector(up, scale(n, up.dot(n)))
      v = unit(projected)
      return nil unless v

      u = unit(v.cross(n))
      return nil unless u

      frame_from_axes(mode, corners, u, v, n)
    end

    # 相机朝向：法线取指向相机的一侧（与相机视线方向相反），保证默认正面朝向观察者。
    def frame_facing_camera(mode, corners, up, normal_candidate, view_direction)
      n0 = unit(normal_candidate)
      view = unit(view_direction)
      return nil unless n0 && view

      n = n0.dot(view) > 0 ? scale(n0, -1.0) : n0
      frame_with_fixed_normal(mode, corners, up, n)
    end

    def frame_from_axes(mode, corners, u, v, n)
      p0 = corners.first
      xs = corners.map { |pt| sub(pt, p0).dot(u) }
      ys = corners.map { |pt| sub(pt, p0).dot(v) }
      xmin, xmax = xs.minmax
      ymin, ymax = ys.minmax
      w_in = xmax - xmin
      h_in = ymax - ymin
      return nil if w_in <= TOL_IN || h_in <= TOL_IN

      origin = add(add(p0, scale(u, xmin)), scale(v, ymin))
      bl = origin
      br = add(origin, scale(u, w_in))
      tr = add(br, scale(v, h_in))
      tl = add(origin, scale(v, h_in))

      {
        ok: true,
        mode: mode,
        origin: bl,
        u: u,
        v: v,
        n: n,
        width_mm: SuDoor.inch_to_mm(w_in),
        height_mm: SuDoor.inch_to_mm(h_in),
        corners: [bl, br, tr, tl]
      }
    end

    # ---- 向量与点运算（返回新对象，避免原地修改） ----

    def add(point, vector)
      Geom::Point3d.new(point.x + vector.x, point.y + vector.y, point.z + vector.z)
    end

    def sub(a, b)
      Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z)
    end

    def sub_vector(a, b)
      Geom::Vector3d.new(a.x - b.x, a.y - b.y, a.z - b.z)
    end

    def scale(vector, factor)
      Geom::Vector3d.new(vector.x * factor, vector.y * factor, vector.z * factor)
    end

    def unit(vector)
      return nil unless vector

      len = vector.length
      return nil if len <= 1e-12

      Geom::Vector3d.new(vector.x / len, vector.y / len, vector.z / len)
    end
  end
end

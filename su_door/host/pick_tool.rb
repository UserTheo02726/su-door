# frozen_string_literal: true

require 'sketchup.rb'
require_relative '../version'
require_relative 'pick_geometry'

module SuDoor
  # 三种画板区域拾取工具（A 选面、B 两点、C 三点）的 SketchUp::Tool 实现。
  # 纯几何校验在 PickGeometry 中完成，这里只负责鼠标/键盘状态机、状态栏提示与叠加预览，
  # 拾取过程中不修改模型几何。
  class PickTool
    MODE_LABELS = { face: '选面', two_points: '两点', three_points: '三点' }.freeze
    PLANE_LOCKS = {
      xy: { key: :VK_UP, fallback: 38, label: 'XY 水平面（蓝轴 ↑）' },
      xz: { key: :VK_LEFT, fallback: 37, label: 'XZ 竖直面（绿轴 ←）' },
      yz: { key: :VK_RIGHT, fallback: 39, label: 'YZ 竖直面（红轴 →）' }
    }.freeze

    COLOR_BLUE = Sketchup::Color.new(2, 132, 199)
    COLOR_FILL = begin
      Sketchup::Color.new(14, 165, 233, 34)
    rescue ArgumentError
      Sketchup::Color.new(14, 165, 233)
    end
    COLOR_ORANGE = Sketchup::Color.new(249, 115, 22)
    COLOR_GREEN = Sketchup::Color.new(16, 185, 129)
    COLOR_TEXT = Sketchup::Color.new(15, 23, 42)
    COLOR_INVALID = Sketchup::Color.new(204, 58, 52)

    def initialize(mode, on_complete: nil, on_cancel: nil, on_mode: nil, on_activate: nil, on_deactivate: nil)
      @mode = mode.to_sym
      raise ArgumentError, "不支持的拾取方式：#{mode}" unless MODE_LABELS.key?(@mode)

      @on_complete = on_complete
      @on_cancel = on_cancel
      @on_mode = on_mode
      @on_activate = on_activate
      @on_deactivate = on_deactivate
      reset_state
    end

    # ---------------- SketchUp::Tool 回调 ----------------

    def activate
      @model = Sketchup.active_model
      reset_state
      update_prompt
      Sketchup.active_model.active_view.invalidate
      @on_activate&.call(self)
    end

    def deactivate(_view)
      # 仅通知激活态变化，不在这里切工具或重绘，避免外部切工具时重入。
      return if @finished

      @finished = true
      clear_hover
      @on_deactivate&.call(self)
    end

    def onKeyDown(key, _repeat, _flags, view)
      if @mode == :two_points && !@finished
        plane = lock_plane_for_key(key)
        if plane
          toggle_plane_lock(plane, view)
          return true
        end
      end
      return false unless key == 9

      modes = MODE_LABELS.keys
      switch_mode(modes[(modes.index(@mode) + 1) % modes.length], view)
      true
    end

    def getMenu(menu)
      MODE_LABELS.each do |mode, label|
        menu.add_item(label) { switch_mode(mode, Sketchup.active_model.active_view) }
      end
    end

    def onMouseMove(_flags, x, y, view)
      return if @finished

      if @mode == :face
        update_face_hover(view, x, y)
      else
        update_point_hover(view, x, y)
      end
      view.invalidate
    end

    def onLButtonDown(_flags, x, y, view)
      return if @finished

      if @mode == :face
        click_face(view, x, y)
      else
        click_point(view, x, y)
      end
    end

    # 按 Esc 时回退一个点；已无点可退则退出工具。返回 true 表示工具继续保留。
    def onCancel(reason, view)
      if reason.zero? && step_back!
        view.invalidate
      else
        cancel_tool
      end
    end

    def draw(view)
      return if @finished

      begin
        case @mode
        when :face
          draw_face_highlight(view)
        else
          draw_point_preview(view)
        end
      rescue StandardError => e
        warn "[su-door] 拾取预览绘制失败：#{e.class}: #{e.message}"
      end
    end

    # ---------------- 状态机 ----------------

    def switch_mode(mode, view)
      return if @finished || !MODE_LABELS.key?(mode)

      @mode = mode
      reset_state
      update_prompt
      view.invalidate
      @on_mode&.call(mode)
    end

    private

    def reset_state
      @points = []
      @references = []
      @plane_lock = nil
      @hover_ip = nil
      @hover_point = nil
      @hover_face = nil
      @hover_transform = nil
      @hover_space = nil
      @hover_points = nil
      @hover_valid = false
      @finished = false
      @last_status = nil
    end

    def clear_hover
      @hover_ip = nil
      @hover_point = nil
      @hover_face = nil
      @hover_transform = nil
      @hover_space = nil
      @hover_points = nil
      @hover_valid = false
    end

    def update_face_hover(view, x, y)
      face, world_tf = pick_face(view, x, y)
      if face.nil? || world_tf.nil?
        clear_hover
        update_status("选面：#{MODE_LABELS[:face]}需要将鼠标悬停在完整矩形面上再单击")
        return
      end

      @hover_face = face
      @hover_transform = world_tf
      check = PickGeometry.validate_face(face, world_tf)
      if check[:ok]
        space = PickGeometry.space_from_face(face, camera_up: camera_up(view), transform: world_tf, view_direction: view.camera.direction)
        if space[:ok]
          @hover_space = space
          @hover_points = PickGeometry.corners_of(space)
          @hover_valid = true
          update_status(
            "选面：#{SuDoor.format_mm(space[:width_mm])} × #{SuDoor.format_mm(space[:height_mm])} mm 矩形面，单击确认（Esc 取消）"
          )
        else
          @hover_space = nil
          @hover_points = outer_loop_world(face, world_tf)
          @hover_valid = false
          update_status("选面：#{space[:reason]}")
        end
      else
        @hover_space = nil
        @hover_points = outer_loop_world(face, world_tf)
        @hover_valid = false
        update_status("选面：#{check[:reason]}")
      end
    end

    def update_point_hover(view, x, y)
      ip = safe_input_point(view, x, y)
      @hover_ip = ip
      point = ip && ip.valid? && ip.position ? ip.position : nil
      if point && @mode == :two_points && @points.size == 1 && @plane_lock
        point = PickGeometry.project_to_plane(@points[0], point, @plane_lock)
      end
      @hover_point = point
    end

    def click_face(view, x, y)
      face, world_tf, path = pick_face(view, x, y)
      if face.nil? || world_tf.nil?
        update_status('选面：未拾取到有效面，请将鼠标悬停在完整矩形面上再单击', force: true)
        return
      end

      space = PickGeometry.space_from_face(face, camera_up: camera_up(view), transform: world_tf, view_direction: view.camera.direction)
      unless space[:ok]
        @hover_face = face
        @hover_transform = world_tf
        @hover_space = nil
        @hover_points = outer_loop_world(face, world_tf)
        @hover_valid = false
        update_status("选面：#{space[:reason]}", force: true)
        view.invalidate
        return
      end

      @references = [path.map(&:persistent_id)]
      finish_with_space(space)
    end

    def click_point(view, x, y)
      ip = safe_input_point(view, x, y)
      unless ip && ip.valid? && ip.position
        update_status("#{MODE_LABELS[@mode]}：未拾取到有效点，请将鼠标移到模型表面或角点上再单击", force: true)
        return
      end

      @references[@points.length] = ip.instance_path&.to_a&.map(&:persistent_id) || []
      point = ip.position
      case @mode
      when :two_points
        click_two_points(view, point)
      when :three_points
        click_three_points(view, point)
      end
    end

    def click_two_points(view, point)
      if @points.empty?
        @points << point
        update_prompt
        view.invalidate
        return
      end

      space = PickGeometry.two_points(@points[0], point, view_direction: view.camera.direction,
                                                              plane: @plane_lock)
      if space[:ok]
        finish_with_space(space)
      else
        # 仅重取第二点：保留第一个点，等待用户重新点取对角点 2。
        @hover_point = @plane_lock ? PickGeometry.project_to_plane(@points[0], point, @plane_lock) : point
        update_status("两点：#{space[:reason]}", force: true)
      end
    end

    def click_three_points(view, point)
      case @points.size
      when 0
        @points << point
        update_prompt
      when 1
        check = PickGeometry.check_base_edge(@points[0], point)
        if check[:ok]
          @points << point
          update_prompt
        else
          update_status("三点：#{check[:reason]}", force: true)
        end
      when 2
        space = PickGeometry.three_points(@points[0], @points[1], point, view_direction: view.camera.direction)
        if space[:ok]
          finish_with_space(space)
        else
          # 底边保持不动，等待用户重新点取第三个点。
          @hover_point = point
          update_status("三点：#{space[:reason]}", force: true)
        end
      end
      view.invalidate
    end

    def step_back!
      return false if @mode == :face || @points.empty?

      @points.pop
      @references.pop
      clear_hover
      update_prompt
      true
    end

    def finish_with_space(space)
      return if @finished

      region = PickGeometry.region(space, reference_ids: @references.dup)

      @finished = true
      clear_hover
      schedule_select_default
      callback = @on_complete || method(:default_complete)
      callback.call(region)
    rescue StandardError => e
      warn "[su-door] 画板区域拾取完成后的处理失败：#{e.class}: #{e.message}\n#{e.backtrace&.first(5)&.join("\n")}"
      UI.messagebox("su-door：处理画板区域失败：#{e.message}")
    end

    def default_complete(space)
      SuDoor::DialogController.open_for_space(space)
    end

    def cancel_tool
      @finished = true
      clear_hover
      schedule_select_default
      Sketchup.set_status_text('su-door：已取消拾取')
      @on_cancel&.call
    rescue StandardError => e
      warn "[su-door] 取消拾取失败：#{e.message}"
    end

    def schedule_select_default
      model = @model || Sketchup.active_model
      run = proc do
        next unless model && model.valid? && Sketchup.active_model == model
        if model.respond_to?(:tools) && model.tools && model.tools.active_tool &&
           !model.tools.active_tool.equal?(self)
          next
        end
        model.select_tool(nil)
      end
      if defined?(UI) && UI.respond_to?(:start_timer)
        UI.start_timer(0.0, false) { run.call }
      else
        run.call
      end
    end

    def update_prompt
      update_status("#{prompt_text} · Tab 或右键切换取区方式", force: true)
    end

    def prompt_text
      label = MODE_LABELS[@mode]
      case @mode
      when :face
        '选面：将鼠标悬停在完整矩形面上，单击确认（Esc 取消）'
      when :two_points
        lock = @plane_lock ? " · 已锁定#{PLANE_LOCKS[@plane_lock][:label]}" : ''
        if @points.empty?
          "两点：单击矩形门板的一角作为对角点 1（↑蓝轴 / ←绿轴 / →红轴 锁平面，Esc 取消）#{lock}"
        else
          "两点：单击对角点 2，自动识别水平或竖直矩形#{lock}（Esc 重取第 1 点）"
        end
      when :three_points
        case @points.size
        when 0
          '三点：单击底边起点 1（Esc 取消）'
        when 1
          '三点：单击底边终点 2（Esc 重取第 1 点）'
        else
          '三点：单击底边上方任意点 3，取到基线的垂距为高（Esc 重取第 2 点）'
        end
      end
    end

    def update_status(text, force: false)
      return if !force && text == @last_status

      @last_status = text
      Sketchup.set_status_text(text.to_s)
    end

    def virtual_key(name, fallback)
      return Object.const_get(name) if Object.const_defined?(name)
      return Sketchup.const_get(name) if defined?(Sketchup) && Sketchup.const_defined?(name)

      fallback
    end

    def lock_plane_for_key(key)
      PLANE_LOCKS.each do |plane, info|
        return plane if key == virtual_key(info[:key], info[:fallback])
      end
      nil
    end

    def toggle_plane_lock(plane, view)
      @plane_lock = @plane_lock == plane ? nil : plane
      update_prompt
      view.invalidate if view
    end

    # ---------------- 拾取辅助 ----------------

    # 返回 [face, world_transform, path]；只接受 PickHelper 拾取路径中的第一个 Face。
    # PickHelper#transformation_at 把叶子实体换算到 active_entities 坐标；
    # 在编辑上下文中 SketchUp 的 active_entities API 直接使用世界坐标，因此它就是世界变换。
    def pick_face(view, x, y)
      ph = view.pick_helper
      ph.do_pick(x, y)
      ph.count.to_i.times do |i|
        leaf = ph.leaf_at(i)
        next unless leaf.is_a?(Sketchup::Face)

        world_tf = ph.transformation_at(i)
        next unless world_tf.is_a?(Geom::Transformation)

        return [leaf, world_tf, ph.path_at(i)]
      end
      [nil, nil]
    rescue StandardError => e
      warn "[su-door] 拾取面失败：#{e.class}: #{e.message}"
      [nil, nil]
    end

    def safe_input_point(view, x, y)
      ip = view.inputpoint(x, y)
      ip && ip.valid? ? ip : nil
    rescue StandardError => e
      warn "[su-door] 拾取点失败：#{e.class}: #{e.message}"
      nil
    end

    def camera_up(view)
      up = view.camera.up
      Geom::Vector3d.new(up.x, up.y, up.z)
    rescue StandardError
      nil
    end

    def outer_loop_world(face, world_tf)
      face.outer_loop.vertices.map { |v| v.position.transform(world_tf) }
    rescue StandardError
      nil
    end

    # ---------------- 叠加绘制（不写入模型） ----------------

    def draw_face_highlight(view)
      points = @hover_points
      return unless points && points.size >= 3

      if @hover_valid
        draw_fill(view, points)
        draw_loop(view, points, COLOR_BLUE, 4)
        draw_markers(view, points, 9, COLOR_GREEN)
        if @hover_space
          text = dimension_text(@hover_space[:width_mm], @hover_space[:height_mm])
          draw_centered_label(view, points, text)
        end
      else
        draw_loop(view, points, COLOR_INVALID, 2)
        draw_markers(view, points, 5, COLOR_INVALID)
      end
    end

    def draw_point_preview(view)
      draw_markers(view, @points, 10, COLOR_ORANGE)
      draw_markers(view, [@hover_point], 9, COLOR_GREEN) if @hover_point

      case @mode
      when :two_points
        return unless @points.size == 1 && @hover_point

        preview = PickGeometry.two_points(@points[0], @hover_point, view_direction: view.camera.direction,
                                                                  plane: @plane_lock)
        if preview[:ok]
          draw_region(view, preview)
        else
          draw_segment(view, @points[0], @hover_point, COLOR_ORANGE, 4)
        end
      when :three_points
        if @points.size == 1 && @hover_point
          draw_segment(view, @points[0], @hover_point, COLOR_ORANGE, 4)
        elsif @points.size == 2
          draw_segment(view, @points[0], @points[1], COLOR_ORANGE, 4)
          draw_base_length_label(view, @points[0], @points[1])
          return unless @hover_point

          preview = PickGeometry.three_points(@points[0], @points[1], @hover_point, view_direction: view.camera.direction)
          if preview[:ok]
            draw_region(view, preview)
          else
            draw_segment(view, @points[0], @hover_point, COLOR_ORANGE, 4)
            draw_segment(view, @points[1], @hover_point, COLOR_ORANGE, 4)
          end
        end
      end
    end

    def draw_region(view, space)
      corners = PickGeometry.corners_of(space)
      unless @mode == :face
        draw_fill(view, corners)
        draw_loop(view, corners, COLOR_BLUE, 4)
      end
      width = space[:width_mm]
      height = space[:height_mm]
      center = PickGeometry.local_to_world(space, width / 2, height / 2, 0)
      distance = SuDoor.inch_to_mm(view.pixels_to_model(45, center))
      tip = PickGeometry.local_to_world(space, width / 2, height / 2, distance)
      draw_segment(view, center, tip, COLOR_ORANGE, 3)
      draw_centered_label(view, corners, dimension_text(width, height))
    end

    def draw_fill(view, points)
      return unless points && points.size == 4

      view.drawing_color = COLOR_FILL
      view.line_width = 1
      view.draw(GL_QUADS, points)
    end

    def dimension_text(width, height)
      "外侧  #{SuDoor.format_mm(width)} × #{SuDoor.format_mm(height)} mm"
    end

    def draw_centered_label(view, corners, text)
      center_3d = corners_center(corners)
      return unless center_3d

      draw_screen_text(view, center_3d, text)
    end

    def draw_base_length_label(view, a, b)
      midpoint = Geom::Point3d.new((a.x + b.x) / 2.0, (a.y + b.y) / 2.0, (a.z + b.z) / 2.0)
      dx = b.x - a.x
      dy = b.y - a.y
      dz = b.z - a.z
      length_mm = SuDoor.inch_to_mm(Math.sqrt(dx * dx + dy * dy + dz * dz))
      draw_screen_text(view, midpoint, "#{SuDoor.format_mm(length_mm)} mm")
    end

    def draw_screen_text(view, center_3d, text)
      pt = view.screen_coords(center_3d)
      return unless finite_screen_point?(pt)

      align = defined?(TextAlignCenter) ? TextAlignCenter : 0
      view.draw_text(pt, text,
                     font: 'Microsoft YaHei UI', size: 15, bold: true,
                     color: COLOR_TEXT, align: align)
    end

    def corners_center(corners)
      return nil unless corners && !corners.empty?

      count = corners.size.to_f
      Geom::Point3d.new(
        corners.reduce(0.0) { |sum, point| sum + point.x } / count,
        corners.reduce(0.0) { |sum, point| sum + point.y } / count,
        corners.reduce(0.0) { |sum, point| sum + point.z } / count
      )
    end

    def finite_screen_point?(pt)
      return false unless pt && pt.respond_to?(:x) && pt.respond_to?(:y)

      [pt.x, pt.y].all? { |value| value.is_a?(Numeric) && value.finite? }
    rescue StandardError
      false
    end

    def draw_loop(view, points, color, width)
      return unless points && points.size >= 2

      view.drawing_color = color
      view.line_width = width
      view.draw(GL_LINE_LOOP, points)
    end

    def draw_segment(view, a, b, color, width)
      return unless a && b

      view.drawing_color = color
      view.line_width = width
      view.draw(GL_LINES, [a, b])
    end

    def draw_markers(view, points, size, color)
      return unless points && !points.empty?

      view.draw_points(points, size, 2, color)
    rescue StandardError
      # 标记点仅用于提示，绘制失败不影响拾取。
      nil
    end
  end
end

# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/main'
require_relative 'host_bridge_test'

T.test('命名约定：对外标识统一使用 su-door') do
  T.assert_equal('su-door 柜门生成', SuDoor::EXTENSION_NAME)
  T.assert_equal('su-door', SuDoor::SECTION)
  T.assert_equal('su-door', SuDoor::Builder::DICT)
  T.assert_equal('su-door 门板', SuDoor::Builder::DOOR_MATERIAL)
end

T.test('入口装配：菜单与工具栏共用一条命令及本地图标') do
  command = SuDoor::Main.command
  T.assert(command.is_a?(UI::Command))
  T.assert_equal('logo_24.png', File.basename(command.small_icon))
  T.assert_equal('logo_32.png', File.basename(command.large_icon))
  [command.small_icon, command.large_icon].each do |icon|
    T.assert_equal("\x89PNG\r\n\x1A\n".b, File.binread(icon, 8))
  end
  T.assert_equal(1, SuDoor::Main.toolbar.count)
  SuDoor::Main.setup
  T.assert(command.equal?(SuDoor::Main.command))
end

T.test('未预选先打开面板，收到首拾请求后按 Tab 可循环三种方式') do
  model = Sketchup.active_model
  previous = model.selection.to_a
  model.selection.clear
  panel = SuDoor::Main.start_pick
  begin
    T.assert(panel.is_a?(SuDoor::DialogController::Panel))
    T.assert_equal(nil, panel.send(:snapshot, 0)['state']['region'])
    panel_request(panel, 1, 0, 'repick', method: 'face')
    tool = model.tools.active_tool
    T.assert(tool.is_a?(SuDoor::PickTool))
    T.assert_raises(ArgumentError) { SuDoor::PickTool.new(:invalid) }
    %i[two_points three_points face].each do |mode|
      tool.instance_variable_get(:@points) << T.mm_point(0, 0, 0)
      T.assert(tool.onKeyDown(9, 1, 0, model.active_view))
      T.assert_equal(mode, tool.instance_variable_get(:@mode))
      T.assert_equal([], tool.instance_variable_get(:@points))
    end
  ensure
    panel.close if panel.is_a?(SuDoor::DialogController::Panel)
    model.selection.add(previous) unless previous.empty?
  end
end

T.test('生成只接受当前快照，成功后重复点击不再创建实体') do
  model = Sketchup.active_model
  before = model.entities.size
  panel = SuDoor::DialogController::Panel.new(T.region, store: SuDoorMemoryStore.new)
  begin
    result = panel_request(panel, 1, 0, 'generate', count: 2, params: { 'cols' => 8 })
    T.assert_equal(nil, result)
    panel_request(panel, 2, 0, 'generate', count: 2)
    T.assert_equal(before + 2, model.entities.size)
  ensure
    panel.close
    Sketchup.undo if model.entities.size > before
  end
end

T.test('预选一个矩形面直接取区，保留选择，正面朝观察者') do
  T.with_temp_model do |model|
    face = model.entities.add_face(T.rect_points(0, 0, 900, 720))
    model.selection.clear
    model.selection.add(face)
    region = SuDoor::Main.preselected_region(model)
    T.assert_equal('face', region['mode'])
    T.assert_equal([[face.persistent_id]], region['reference_ids'])
    T.assert(Geom::Vector3d.new(region['n']).dot(model.active_view.camera.direction) <= 0)
    T.assert_equal([face], model.selection.to_a)
    model.selection.add(face.edges.first)
    T.assert_equal(nil, SuDoor::Main.preselected_region(model))
  end
end

T.test('参考面被删除后生成暂停，保留草稿并提示重新拾取') do
  T.with_temp_model do |model|
    face = model.entities.add_face(T.rect_points(0, 0, 900, 720))
    region = T.region.merge('mode' => 'face', 'reference_ids' => [[face.persistent_id]])
    panel = SuDoor::DialogController::Panel.new(region, store: SuDoorMemoryStore.new)
    begin
      edited = panel_request(panel, 1, 0, 'set', field: 'offset', value: -18)
      face.erase!
      result = panel_request(panel, 2, 1, 'generate', count: 2)
      T.assert_equal('reference', result['error']['code'])
      T.assert(result['reference_error']['message'].include?('重新拾取'))
      T.assert_equal(edited['state'], result['state'])
    ensure
      panel.close
    end
  end
end

T.test('视口轮廓和开向线随进退量更新，关闭后清空且不写实体') do
  model = Sketchup.active_model
  before = [model.entities.size, model.layers.size, model.materials.size]
  preview = SuDoor::PreviewTool.new(model) { preview.close }
  session = SuDoor::Session.new(T.region)
  begin
    preview.update(session)
    T.assert_in_delta(-18, SuDoor.inch_to_mm(preview.getExtents.min.y))
    T.set(session, 'offset', -18)
    preview.update(session)
    T.assert_in_delta(0, SuDoor.inch_to_mm(preview.getExtents.min.y))
    T.assert_in_delta(18, SuDoor.inch_to_mm(preview.getExtents.max.y))
    lines = []
    view = Struct.new(:line_width, :drawing_color, :line_stipple).new
    view.define_singleton_method(:draw) { |_mode, points| lines << [line_stipple, points.size] }
    preview.draw(view)
    T.assert_equal([['', 48], ['-', 8]], lines)
    preview.onCancel(0, model.active_view)
    T.assert(!model.tools.active_tool.equal?(preview))
    T.assert(preview.getExtents.empty?)
    preview.draw(view)
    T.assert_equal(2, lines.size)
    T.assert_equal(before, [model.entities.size, model.layers.size, model.materials.size])
  ensure
    preview.close
  end
end

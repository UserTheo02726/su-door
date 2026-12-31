# frozen_string_literal: true

require 'json'
require_relative 'test_helper'
require_relative '../su_door/builder'

T = SuDoorTest unless defined?(T)

def bt_children(parent)
  parent.entities.grep(Sketchup::Group)
end

def bt_kind(group)
  group.get_attribute('su-door', 'kind')
end

def bt_by_name(parent, name)
  bt_children(parent).find { |g| g.name == name }
end

T.test('生成：外盖 3×2 生成 6 扇门板与自动立板，组变换/实体/属性/撤销正确') do
  model = Sketchup.active_model
  space = T.frame_space(764.0, 1084.0)
  params = SuDoor::Params.build(
    space,
    prefs: { 'cols' => 3, 'rows' => 2, 'cabinet_name' => '' },
    depth: 580.0
  )
  layout = SuDoor::Layout.compute(space, params)
  T.assert(layout[:ok], layout[:errors].join('；'))

  result = SuDoor::Builder.build(model, space, params, layout)
  T.assert(result[:ok], result[:error].to_s)
  parent = result[:group]
  T.assert(parent && parent.valid?, '父组应有效')
  T.assert_equal('柜门 764×1084', parent.name)
  T.assert_equal({ doors: 6, dividers: 1, shelves: 0 }, result[:counts])

  children = bt_children(parent)
  T.assert_equal(7, children.size)
  T.assert(children.all? { |g| g.definition.manifold? }, '每个子组都应是封闭实体')
  T.assert(children.all? { |g| g.volume.positive? }, '每个子组体积应为正')

  doors = children.select { |g| bt_kind(g) == 'door' }
  T.assert_equal(6, doors.size)
  names = doors.map(&:name)
  %w[门板\ 1-1\ 左开 门板\ 1-2\ 右开 门板\ 1-3\ 左开 门板\ 2-1\ 左开 门板\ 2-2\ 右开 门板\ 2-3\ 左开].each do |expected|
    T.assert(names.include?(expected), "缺少门板 #{expected}，实际 #{names.inspect}")
  end

  # 单扇 264×557×18，体积正确
  door_size = JSON.parse(doors.first.get_attribute('su-door', 'size_mm'))
  T.assert_in_delta(264.0, door_size['w'], 0.01)
  T.assert_in_delta(557.0, door_size['h'], 0.01)
  T.assert_in_delta(18.0, door_size['thickness'], 0.01)
  T.assert_in_delta(0.0, door_size['z0'], 0.01)
  T.assert_in_delta(18.0, door_size['z1'], 0.01)
  expected_volume = 264.0 * 557.0 * 18.0 / (25.4**3)
  T.assert_in_delta(expected_volume, doors.first.volume, expected_volume * 0.005)
  T.assert_equal('left', doors.first.get_attribute('su-door', 'opening'))
  T.assert_equal(1, doors.first.get_attribute('su-door', 'row'))
  T.assert_equal('{"top":1.0,"right":1.0,"bottom":1.0,"left":1.0}',
                 doors.first.get_attribute('su-door', 'edge_band'))

  # 自动立板：分界线 2（col 1 与 col 2 之间），整高 1084、深 580，靠前位于 z∈[-580, 0]
  divider = bt_by_name(parent, '立板 2')
  T.assert(divider, '应存在自动立板「立板 2」')
  T.assert_equal('divider', bt_kind(divider))
  T.assert_equal(2, divider.get_attribute('su-door', 'board_index'))
  ds = JSON.parse(divider.get_attribute('su-door', 'size_mm'))
  T.assert_in_delta(18.0, ds['w'], 0.01)
  T.assert_in_delta(1084.0, ds['h'], 0.01)
  T.assert_in_delta(18.0, ds['thickness'], 0.01)
  T.assert_in_delta(580.0, ds['depth'], 0.01)
  T.assert_in_delta(-580.0, ds['z0'], 0.01)
  T.assert_in_delta(0.0, ds['z1'], 0.01)
  expected_divider_volume = 18.0 * 1084.0 * 580.0 / (25.4**3)
  T.assert_in_delta(expected_divider_volume, divider.volume, expected_divider_volume * 0.005)

  # 父组变换：局部 (x 右, y 上, z 外法线) → 世界坐标
  local = Geom::Point3d.new(SuDoor.mm_to_inch(-16.0), SuDoor.mm_to_inch(543.0), 0.0) # 门板 1-1 左下前角
  world = local.transform(parent.transformation)
  T.assert(T.p_close?(world, T.mm_point(-16.0, 0.0, 543.0), 0.01),
           "门板 1-1 前左下角世界坐标应为 (-16, 0, 543)mm，实际 #{world.inspect}")
  local_front = Geom::Point3d.new(SuDoor.mm_to_inch(248.0), SuDoor.mm_to_inch(1100.0), SuDoor.mm_to_inch(18.0))
  world_front = local_front.transform(parent.transformation)
  T.assert(T.p_close?(world_front, T.mm_point(248.0, -18.0, 1100.0), 0.01),
           '外盖门板应沿 -Y（外法线 n=-Y）凸出 18mm')

  # 父组属性字典
  T.assert_equal(SuDoor::VERSION, parent.get_attribute('su-door', 'version'))
  saved_params = JSON.parse(parent.get_attribute('su-door', 'params'))
  T.assert_equal(3, saved_params['cols'])
  T.assert_equal(2, saved_params['rows'])
  T.assert_equal('', saved_params['cabinet_name'])
  saved_space = JSON.parse(parent.get_attribute('su-door', 'space'))
  T.assert_equal('two_points', saved_space['mode'])
  T.assert_in_delta(764.0, saved_space['width_mm'], 0.01)
  T.assert_in_delta(1084.0, saved_space['height_mm'], 0.01)
  saved_summary = JSON.parse(parent.get_attribute('su-door', 'summary'))
  T.assert_equal(6, saved_summary['counts']['doors'])
  T.assert_equal(1, saved_summary['counts']['dividers'])
  T.assert(parent.get_attribute('su-door', 'generated_at').to_s.length > 0, '应记录生成时间')

  T.assert(model.selection.include?(parent), '生成后应选中父组')

  # 单步撤销：一次 undo 即移除整组
  Sketchup.undo
  T.assert(!parent.valid?, '撤销后父组应被移除')
end

T.test('生成：内嵌 + 层板优先，板件位于门板后方且立板被层板切段') do
  model = Sketchup.active_model
  space = T.frame_space(764.0, 1084.0, depth_forward_mm: 600.0)
  params = SuDoor::Params.build(
    space,
    prefs: {
      'cols' => 2, 'rows' => 2, 'mount' => 'inset', 'inset_depth' => 18.0,
      'door_thickness' => 18.0, 'divider_thickness' => 18.0, 'cabinet_name' => '内嵌测试柜'
    }
  )
  params['openings'] = [%w[up up], %w[down down]]
  params['divider_manual'] = [true]
  params['shelf_manual'] = [true]
  params = SuDoor::Params.normalize(params, space)
  layout = SuDoor::Layout.compute(space, params)
  T.assert(layout[:ok], layout[:errors].join('；'))
  T.assert_equal('shelf', layout[:summary][:priority])
  T.assert_equal(3, layout[:boards].size)

  result = SuDoor::Builder.build(model, space, params, layout)
  T.assert(result[:ok], result[:error].to_s)
  parent = result[:group]
  T.assert_equal('内嵌测试柜', parent.name)
  T.assert_equal({ doors: 4, dividers: 2, shelves: 1 }, result[:counts])

  children = bt_children(parent)
  T.assert_equal(7, children.size)
  T.assert(children.all? { |g| g.definition.manifold? }, '每个子组都应是封闭实体')

  # 内嵌门板：379 × 539 × 18，z ∈ [-18, 0]
  door = bt_by_name(parent, '门板 1-1 上开')
  T.assert(door, '应存在「门板 1-1 上开」')
  dsize = JSON.parse(door.get_attribute('su-door', 'size_mm'))
  T.assert_in_delta(379.0, dsize['w'], 0.01)
  T.assert_in_delta(539.0, dsize['h'], 0.01)
  T.assert_in_delta(-18.0, dsize['z0'], 0.01)
  T.assert_in_delta(0.0, dsize['z1'], 0.01)

  # 内嵌时门板退入平面后方：局部 z=-18 → 世界 y=+18（外法线为 -Y）
  door_local = Geom::Point3d.new(SuDoor.mm_to_inch(2.0), SuDoor.mm_to_inch(543.0), SuDoor.mm_to_inch(-18.0))
  door_world = door_local.transform(parent.transformation)
  T.assert(T.p_close?(door_world, T.mm_point(2.0, 18.0, 543.0), 0.01),
           '内嵌门板背面应退入平面后方 18mm')

  # 层板：整宽 764，板厚 18，深 600，z ∈ [-618, -18]
  shelf = bt_by_name(parent, '层板 1')
  T.assert(shelf, '应存在整宽「层板 1」')
  ssize = JSON.parse(shelf.get_attribute('su-door', 'size_mm'))
  T.assert_in_delta(764.0, ssize['w'], 0.01)
  T.assert_in_delta(18.0, ssize['h'], 0.01)
  T.assert_in_delta(600.0, ssize['depth'], 0.01)
  T.assert_in_delta(-618.0, ssize['z0'], 0.01)
  T.assert_in_delta(-18.0, ssize['z1'], 0.01)

  # 立板被层板切为两段：每段高 (1084 - 18) / 2 = 533
  seg1 = bt_by_name(parent, '立板 1 段1')
  seg2 = bt_by_name(parent, '立板 1 段2')
  T.assert(seg1 && seg2, '立板应分为 段1、段2 两段')
  [seg1, seg2].each do |seg|
    size = JSON.parse(seg.get_attribute('su-door', 'size_mm'))
    T.assert_in_delta(18.0, size['w'], 0.01)
    T.assert_in_delta(533.0, size['h'], 0.01)
    T.assert_in_delta(-618.0, size['z0'], 0.01)
    T.assert_in_delta(-18.0, size['z1'], 0.01)
  end
  expected_volume = 18.0 * 533.0 * 600.0 / (25.4**3)
  T.assert_in_delta(expected_volume, seg1.volume, expected_volume * 0.005)

  # 板件应在门板后方（门板最靠后 z=-18，板件前端 z1=-18）
  T.assert(ssize['z1'] <= dsize['z0'] + 1e-6, '层板前端不应超过门板背面')

  # 清理：撤销本次生成
  Sketchup.undo
  T.assert(!parent.valid?)
end

T.test('生成：布局无效时直接返回失败且不改动模型') do
  model = Sketchup.active_model
  space = T.frame_space(764.0, 1084.0)
  params = SuDoor::Params.build(space, prefs: { 'cols' => 3, 'rows' => 2, 'blank_top' => 600.0, 'blank_bottom' => 500.0 })
  layout = SuDoor::Layout.compute(space, params)
  T.assert(!layout[:ok])

  before = model.entities.grep(Sketchup::Group).size
  result = SuDoor::Builder.build(model, space, params, layout)
  T.assert(!result[:ok])
  T.assert(result[:error].include?('留空'), result[:error].inspect)
  T.assert_equal(before, model.entities.grep(Sketchup::Group).size)
end

T.test('生成：自定义柜体名称去除首尾空白后写入组名与属性') do
  model = Sketchup.active_model
  space = T.frame_space(600.0, 800.0)
  params = SuDoor::Params.build(space, prefs: { 'cols' => 1, 'rows' => 1, 'cabinet_name' => '  餐边柜  ' })
  layout = SuDoor::Layout.compute(space, params)
  result = SuDoor::Builder.build(model, space, params, layout)
  T.assert(result[:ok], result[:error].to_s)
  parent = result[:group]
  T.assert_equal('餐边柜', parent.name)
  T.assert_equal('餐边柜', JSON.parse(parent.get_attribute('su-door', 'params'))['cabinet_name'])
  T.assert_equal(1, bt_children(parent).size)
  Sketchup.undo
  T.assert(!parent.valid?)
end

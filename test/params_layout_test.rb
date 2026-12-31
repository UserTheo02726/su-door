# frozen_string_literal: true

require_relative 'test_helper'

T = SuDoorTest

# ---------------- Params ----------------

T.test('参数：默认值构建（单列单行、外盖、探测深度）') do
  space = T.layout_space(764.0, 1084.0, depth: 582.0)
  p = SuDoor::Params.build(space)
  T.assert_equal(1, p['cols'])
  T.assert_equal(1, p['rows'])
  T.assert_equal('overlay', p['mount'])
  T.assert_in_delta(764.0, T.total(p['col_widths']), 1e-6)
  T.assert_in_delta(1084.0, T.total(p['row_heights']), 1e-6)
  T.assert_equal([['left']], p['openings'])
  T.assert_in_delta(582.0, p['depth'], 1e-6)
  T.assert_in_delta(582.0, p['divider_depth'], 1e-6)
  T.assert_equal('测试柜', p['cabinet_name'])
  T.assert_equal([], p['divider_manual'])
  T.assert_equal([], p['shelf_manual'])
end

T.test('参数：未探测到深度时回退到默认 550') do
  space = T.layout_space(600.0, 800.0, depth: nil)
  p = SuDoor::Params.build(space)
  T.assert_in_delta(550.0, p['depth'], 1e-6)
  T.assert_in_delta(550.0, p['divider_depth'], 1e-6)
end

T.test('参数：列宽/行高按目标总量自动归一化') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 3, rows: 2)
  # 人为打乱列宽，normalize 后应重新等比例归一到 764
  p['col_widths'] = [100.0, 200.0, 300.0]
  n = SuDoor::Params.normalize(p, space)
  T.assert_in_delta(764.0, T.total(n['col_widths']), 1e-6)
  T.assert_in_delta(764.0 / 6, n['col_widths'][0], 1e-6)
  T.assert_in_delta(764.0 * 2 / 6, n['col_widths'][1], 1e-6)
  T.assert_in_delta(764.0 * 3 / 6, n['col_widths'][2], 1e-6)

  p['blank_top'] = 200.0
  n2 = SuDoor::Params.normalize(p, space)
  T.assert_in_delta(884.0, T.total(n2['row_heights']), 1e-6)
  T.assert_in_delta(442.0, n2['row_heights'][0], 1e-6)
end

T.test('参数：cols/rows 变化时补齐数组与缺省开门方向') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 2, rows: 1)
  p['cols'] = 4
  p['rows'] = 2
  p['openings'] = [%w[right down]]
  p['divider_manual'] = [true]
  n = SuDoor::Params.normalize(p, space)
  T.assert_equal(4, n['openings'][0].size)
  T.assert_equal(2, n['openings'].size)
  T.assert_equal(%w[right down left right], n['openings'][0])
  T.assert_equal(%w[left right left right], n['openings'][1])
  T.assert_equal([true, false, false], n['divider_manual'])
  T.assert_equal([false], n['shelf_manual'])
end

T.test('参数：cols/rows 超界时被限制在 1..9') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space)
  p['cols'] = 99
  p['rows'] = -3
  n = SuDoor::Params.normalize(p, space)
  T.assert_equal(SuDoor::Params::MAX_GRID, n['cols'])
  T.assert_equal(1, n['rows'])
end

T.test('参数：smart_depth 开启时立板深自动等于总深') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space)
  p['depth'] = 600.0
  p['divider_depth'] = 123.0
  p['smart_depth'] = true
  n = SuDoor::Params.normalize(p, space)
  T.assert_in_delta(600.0, n['divider_depth'], 1e-6)

  n['smart_depth'] = false
  n['divider_depth'] = 200.0
  n2 = SuDoor::Params.normalize(n, space)
  T.assert_in_delta(200.0, n2['divider_depth'], 1e-6)
end

T.test('参数：preferences 仅保留界面配置项并可用于重建') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 3, rows: 2, blank_top: 100.0)
  p['cabinet_name'] = '玄关柜'
  p['flip_normal'] = true
  p['openings'][0][1] = 'up'
  p['divider_manual'][0] = true
  prefs = SuDoor::Params.preferences(p)
  T.assert(!prefs.key?('cabinet_name'))
  T.assert(!prefs.key?('openings'))
  T.assert(!prefs.key?('divider_manual'))
  T.assert_equal(3, prefs['cols'])
  rebuilt = SuDoor::Params.build(space, prefs: prefs)
  T.assert_equal(3, rebuilt['cols'])
  T.assert_equal(2, rebuilt['rows'])
  T.assert_in_delta(100.0, rebuilt['blank_top'], 1e-6)
  T.assert_equal(%w[left right left], rebuilt['openings'][0])
  T.assert_equal([false, false], rebuilt['divider_manual'])
end

# ---------------- Layout 基准 ----------------

T.test('布局：外盖 764×1084、3 列 2 行、延伸 18、间隙 2 → 单扇 264×557') do
  space = T.layout_space
  p = T.overlay_params(space, cols: 3, rows: 2)
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal(6, lay[:doors].size)
  T.assert_in_delta(792.0, lay[:summary][:door_total_w], 1e-6)
  T.assert_in_delta(1114.0, lay[:summary][:door_total_h], 1e-6)
  lay[:doors].each do |d|
    T.assert_in_delta(264.0, d[:w], 1e-6)
    T.assert_in_delta(557.0, d[:h], 1e-6)
  end
  # 横向：-16..248 / 250..514 / 516..780
  T.assert_in_delta(-16.0, lay[:doors][0][:x], 1e-6)
  T.assert_in_delta(250.0, lay[:doors][1][:x], 1e-6)
  T.assert_in_delta(516.0, lay[:doors][2][:x], 1e-6)
  T.assert_in_delta(780.0, lay[:doors][2][:x] + lay[:doors][2][:w], 1e-6)
  # 纵向：上行 y=543..1100，下行 y=-16..541
  top = lay[:doors].find { |d| d[:row] == 0 }
  bottom = lay[:doors].find { |d| d[:row] == 1 }
  T.assert_in_delta(543.0, top[:y], 1e-6)
  T.assert_in_delta(1100.0, top[:y] + top[:h], 1e-6)
  T.assert_in_delta(-16.0, bottom[:y], 1e-6)
  T.assert_in_delta(541.0, bottom[:y] + bottom[:h], 1e-6)
  # z 范围：外盖贴平面向外凸出门板厚
  T.assert_in_delta(0.0, top[:z0], 1e-6)
  T.assert_in_delta(18.0, top[:z1], 1e-6)
end

T.test('布局：内嵌 764×1084、3 列 2 行 → 单扇 252×539，退入 18mm') do
  space = T.layout_space
  p = T.overlay_params(space, cols: 3, rows: 2)
  p['mount'] = 'inset'
  p['inset_depth'] = 18.0
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_in_delta(756.0, lay[:summary][:door_total_w], 1e-6)
  T.assert_in_delta(1078.0, lay[:summary][:door_total_h], 1e-6)
  lay[:doors].each do |d|
    T.assert_in_delta(252.0, d[:w], 1e-6)
    T.assert_in_delta(539.0, d[:h], 1e-6)
    T.assert_in_delta(-18.0, d[:z0], 1e-6)
    T.assert_in_delta(0.0, d[:z1], 1e-6)
  end
  xs = lay[:doors].select { |d| d[:row] == 0 }.map { |d| d[:x] }.sort
  T.assert_in_delta(2.0, xs[0], 1e-6)
  T.assert_in_delta(256.0, xs[1], 1e-6)
  T.assert_in_delta(510.0, xs[2], 1e-6)
  T.assert_in_delta(762.0, xs[2] + 252.0, 1e-6) # W - gap.right
  # 内嵌时盖板延伸不参与计算
  p['extension'] = { 'top' => 50.0, 'right' => 50.0, 'bottom' => 50.0, 'left' => 50.0 }
  lay2 = SuDoor::Layout.compute(space, p)
  T.assert_in_delta(252.0, lay2[:doors][0][:w], 1e-6)
end

T.test('布局：上留空 200（H=1200）→ 两行各 515，上留空区不生成门板') do
  space = T.layout_space(764.0, 1200.0)
  p = T.overlay_params(space, cols: 3, rows: 2, blank_top: 200.0)
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_in_delta(1000.0, lay[:summary][:region_h], 1e-6)
  top = lay[:doors].find { |d| d[:row] == 0 }
  bottom = lay[:doors].find { |d| d[:row] == 1 }
  T.assert_in_delta(515.0, top[:h], 1e-6)
  T.assert_in_delta(515.0, bottom[:h], 1e-6)
  # 最上沿 = 1000 + 18 - 2 = 1016，上方保留 184mm 空隙到 1200
  T.assert_in_delta(1016.0, top[:y] + top[:h], 1e-6)
  T.assert_in_delta(-16.0, bottom[:y], 1e-6)
end

T.test('布局：下留空从底部扣除，门板区域上移') do
  space = T.layout_space(764.0, 1200.0)
  p = T.overlay_params(space, cols: 1, rows: 1, blank_bottom: 300.0)
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  d = lay[:doors][0]
  # 区域 y ∈ [300, 1200]；门板高 900 + 18 + 18 - 4 = 932，下沿 300 - 18 + 2 = 284
  T.assert_in_delta(932.0, d[:h], 1e-6)
  T.assert_in_delta(284.0, d[:y], 1e-6)
  T.assert_in_delta(1216.0, d[:y] + d[:h], 1e-6)
end

T.test('布局：列宽不等时分摊门板总宽，首尾间隙正确') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 3, rows: 1)
  p['col_widths'] = [200.0, 300.0, 264.0]
  p = SuDoor::Params.normalize(p, space)
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  total = 764.0 + 36.0 - (2 + 2 + 2 * 2)
  widths = lay[:summary][:door_widths]
  T.assert_in_delta(total * 200.0 / 764.0, widths[0], 1e-6)
  T.assert_in_delta(total * 300.0 / 764.0, widths[1], 1e-6)
  T.assert_in_delta(total * 264.0 / 764.0, widths[2], 1e-6)
  T.assert_in_delta(total, T.total(widths), 1e-6)
  xs = lay[:doors].map { |d| d[:x] }
  T.assert_in_delta(-16.0, xs[0], 1e-6)
  T.assert_in_delta(764.0 + 18.0 - 2.0, xs[2] + widths[2], 1e-6)
  T.assert_in_delta(2.0, xs[1] - (xs[0] + widths[0]), 1e-6)
  T.assert_in_delta(2.0, xs[2] - (xs[1] + widths[1]), 1e-6)
end

T.test('布局：四向间隙不同时总间隙计算正确') do
  space = T.layout_space(800.0, 1000.0)
  p = T.overlay_params(space, cols: 2, rows: 2)
  p['gap'] = { 'top' => 4.0, 'right' => 3.0, 'bottom' => 2.0, 'left' => 1.0 }
  p['extension'] = { 'top' => 0.0, 'right' => 20.0, 'bottom' => 10.0, 'left' => 0.0 }
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  # 横向总间隙 = 1 + 3 + 1 × 2 = 6；总宽 = 800 + 0 + 20 - 6 = 814
  T.assert_in_delta(814.0, lay[:summary][:door_total_w], 1e-6)
  # 纵向总间隙 = 4 + 2 + 1 × 3 = 9；总高 = 1000 + 0 + 10 - 9 = 1001
  T.assert_in_delta(1001.0, lay[:summary][:door_total_h], 1e-6)
  left = lay[:doors].find { |d| d[:row] == 0 && d[:col] == 0 }
  T.assert_in_delta(1.0, left[:x], 1e-6) # -ext.left + gap.left
  T.assert_in_delta(1000.0 + 0.0 - 4.0, left[:y] + left[:h], 1e-6) # 区域顶 + ext.top(0) - gap.top(4)
end

# ---------------- 校验与错误 ----------------

T.test('布局：上留空 + 下留空 >= 总高时报告错误') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 1, rows: 1, blank_top: 600.0, blank_bottom: 500.0)
  lay = SuDoor::Layout.compute(space, p)
  T.assert(!lay[:ok])
  T.assert(lay[:errors].any? { |m| m.include?('留空') }, lay[:errors].inspect)
  T.assert_equal([], lay[:doors])
end

T.test('布局：负间隙、零厚度、过大间隙均报告错误') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 3, rows: 2)
  p['gap']['left'] = -1.0
  T.assert(!SuDoor::Layout.compute(space, p)[:ok])

  p = T.overlay_params(space, cols: 3, rows: 2)
  p['door_thickness'] = 0.0
  T.assert(!SuDoor::Layout.compute(space, p)[:ok])

  p = T.overlay_params(space, cols: 3, rows: 2)
  p['gap'] = { 'top' => 500.0, 'right' => 500.0, 'bottom' => 500.0, 'left' => 500.0 }
  lay = SuDoor::Layout.compute(space, p)
  T.assert(!lay[:ok])
  T.assert(lay[:errors].any? { |m| m.include?('门板总') }, lay[:errors].inspect)
end

T.test('布局：未启用任何板件时不校验立板厚/深；启用后为 0 报错') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 2, rows: 1)
  p['divider_thickness'] = 0.0
  p['smart_depth'] = false
  p['divider_depth'] = 0.0
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal([], lay[:boards])

  p['divider_manual'] = [true]
  lay2 = SuDoor::Layout.compute(space, p)
  T.assert(!lay2[:ok])
  T.assert(lay2[:errors].any? { |m| m.include?('立板厚度') || m.include?('立板深度') }, lay2[:errors].inspect)
end

# ---------------- 立板/层板规则 ----------------

T.test('布局：默认开门方向为左/右交替') do
  space = T.layout_space
  p = T.overlay_params(space, cols: 3, rows: 2)
  T.assert_equal([%w[left right left], %w[left right left]], p['openings'])
  lay = SuDoor::Layout.compute(space, p)
  # 3 列默认 L,R,L：分界线 0 两侧为 L|R（合页都在外侧），不需要立板；
  # 分界线 1 两侧为 R|L（合页都落在分界线上），自动增加立板。
  T.assert_equal([false, true], lay[:summary][:auto_dividers])
  T.assert_equal([false, true], lay[:summary][:active_dividers])
  T.assert_equal([false], lay[:summary][:auto_shelves])
  T.assert_equal(1, lay[:summary][:counts][:dividers])
  T.assert_equal(0, lay[:summary][:counts][:shelves])
  T.assert_equal('divider', lay[:summary][:priority])
end

T.test('布局：左右开门智能识别立板位置') do
  space = T.layout_space
  p = T.overlay_params(space, cols: 3, rows: 1)
  # 规则：分界线左侧门为右开，或右侧门为左开 → 自动立板
  p['openings'] = [%w[right left left]]
  lay = SuDoor::Layout.compute(space, p)
  # 边界0：col0=right → 立板；边界1：col1=left → 立板
  T.assert_equal([true, true], lay[:summary][:auto_dividers])
  p['openings'] = [%w[left left right]]
  lay = SuDoor::Layout.compute(space, p)
  # 边界0：col1=left → 立板；边界1：col1=left 且 col2=right → 无
  T.assert_equal([true, false], lay[:summary][:auto_dividers])
  p['openings'] = [%w[left right right]]
  lay = SuDoor::Layout.compute(space, p)
  # 边界0：left|right → 无；边界1：col1=right → 立板
  T.assert_equal([false, true], lay[:summary][:auto_dividers])
end

T.test('布局：上下开门智能识别层板位置，且优先规则切换为层板优先') do
  space = T.layout_space(764.0, 1600.0)
  p = T.overlay_params(space, cols: 1, rows: 3)
  # 规则：分界线上方门为下开，或下方门为上开 → 自动层板
  p['openings'] = [%w[down], %w[up], %w[up]]
  lay = SuDoor::Layout.compute(space, p)
  # 边界0：row0=down → 层板；边界1：row1=up → 层板
  T.assert_equal([true, true], lay[:summary][:auto_shelves])
  T.assert_equal('shelf', lay[:summary][:priority])
  T.assert_equal(2, lay[:summary][:counts][:shelves])
  T.assert_equal(0, lay[:summary][:counts][:dividers])

  p['openings'] = [%w[up], %w[up], %w[down]]
  lay2 = SuDoor::Layout.compute(space, p)
  # 边界0：row1=up → 层板；边界1：row1=up 且 row2=down → 无
  T.assert_equal([true, false], lay2[:summary][:auto_shelves])
  T.assert_equal(1, lay2[:summary][:counts][:shelves])

  p['openings'] = [%w[up], %w[down], %w[down]]
  lay3 = SuDoor::Layout.compute(space, p)
  T.assert_equal([false, true], lay3[:summary][:auto_shelves])
end

T.test('布局：立板切层板 —— 立板整高，层板按立板厚度分段') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 3, rows: 2)
  p['divider_manual'] = [true, true]
  p['shelf_manual'] = [true]
  p['openings'] = [%w[left right left], %w[left right left]] # 保持立板优先
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal('divider', lay[:summary][:priority])
  dividers = lay[:boards].select { |b| b[:kind] == 'divider' }
  shelves = lay[:boards].select { |b| b[:kind] == 'shelf' }
  T.assert_equal(2, dividers.size)
  T.assert_equal(3, shelves.size)
  dividers.each do |b|
    T.assert_in_delta(1084.0, b[:h], 1e-6)
    T.assert_in_delta(18.0, b[:w], 1e-6)
  end
  # 立板中心线 x = 254.6667 / 509.3333 → 层板分段宽度 245.6667, 236.6667, 245.6667
  widths = shelves.sort_by { |b| b[:x] }.map { |b| b[:w] }
  T.assert_in_delta(245.6667, widths[0], 0.01)
  T.assert_in_delta(236.6667, widths[1], 0.01)
  T.assert_in_delta(245.6667, widths[2], 0.01)
  T.assert_in_delta(764.0, T.total_by(shelves) { |b| b[:w] } + 18.0 * 2, 0.01)
  # 层板与立板不发生体积重叠
  shelves.each do |s|
    dividers.each do |d|
      overlap = s[:x] < d[:x] + d[:w] - 1e-6 && d[:x] < s[:x] + s[:w] - 1e-6
      T.assert(!overlap, '层板与立板在 x 方向不应重叠')
    end
  end
  # 板件在平面后方
  T.assert_in_delta(0.0, dividers[0][:z1], 1e-6)
  T.assert_in_delta(-580.0, dividers[0][:z0], 1e-6)
end

T.test('布局：层板切立板 —— 层板整宽，立板按层板厚度分段') do
  space = T.layout_space(764.0, 1600.0)
  p = T.overlay_params(space, cols: 3, rows: 3)
  p['openings'] = Array.new(3) { Array.new(3) { |c| c == 0 ? 'up' : 'down' } }
  p['divider_manual'] = [true, true]
  p['shelf_manual'] = [true, true]
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal('shelf', lay[:summary][:priority])
  shelves = lay[:boards].select { |b| b[:kind] == 'shelf' }
  dividers = lay[:boards].select { |b| b[:kind] == 'divider' }
  T.assert_equal(2, shelves.size)
  T.assert_equal(6, dividers.size)
  shelves.each { |b| T.assert_in_delta(764.0, b[:w], 1e-6) }
  dividers.each { |b| T.assert_in_delta(18.0, b[:w], 1e-6) }
  # 每个立板被 2 块层板切成 3 段，三段高度之和 = 1600 - 2*18
  dividers.group_by { |b| b[:index] }.each_value do |segs|
    T.assert_equal(3, segs.size)
    T.assert_in_delta(1600.0 - 36.0, T.total_by(segs) { |b| b[:h] }, 1e-6)
    segs.each do |s|
      shelves.each do |sh|
        overlap = s[:y] < sh[:y] + sh[:h] - 1e-6 && sh[:y] < s[:y] + s[:h] - 1e-6
        T.assert(!overlap, '立板与层板在 y 方向不应重叠')
      end
    end
  end
end

T.test('布局：混合上下开与左右开时以立板优先，且内嵌板件位于门板后方') do
  space = T.layout_space(764.0, 1084.0)
  p = T.overlay_params(space, cols: 3, rows: 2)
  p['mount'] = 'inset'
  p['inset_depth'] = 18.0
  p['openings'] = [%w[up up up], %w[left right left]]
  p['divider_manual'] = [false, true]
  p['shelf_manual'] = [true]
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal('divider', lay[:summary][:priority])
  # 内嵌：门板 z ∈ [-18, 0]，板件在其后方 z ∈ [-18-580, -18]
  T.assert_in_delta(-18.0, lay[:summary][:door_z0], 1e-6)
  T.assert_in_delta(0.0, lay[:summary][:door_z1], 1e-6)
  lay[:boards].each do |b|
    T.assert_in_delta(-18.0, b[:z1], 1e-6)
    T.assert_in_delta(-598.0, b[:z0], 1e-6)
  end
end

T.test('布局：全部上/下开时层板自动识别，且层板优先切割手动立板') do
  space = T.layout_space(764.0, 1600.0)
  p = T.overlay_params(space, cols: 3, rows: 3)
  # 全部上/下开 → 层板自动识别（边界0、1两侧均有合页）；上下开不触发立板自动规则
  p['openings'] = [%w[up down up], %w[down up down], %w[up down up]]
  p['divider_manual'] = [true, true]
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal('shelf', lay[:summary][:priority])
  T.assert_equal([false, false], lay[:summary][:auto_dividers])
  T.assert_equal([true, true], lay[:summary][:auto_shelves])
  # 层板 2 整块 + 立板 2×3 段 = 8 块
  T.assert_equal(2, lay[:summary][:counts][:shelves])
  T.assert_equal(6, lay[:summary][:counts][:dividers])
  lay[:boards].select { |b| b[:kind] == 'shelf' }.each { |b| T.assert_in_delta(764.0, b[:w], 1e-6) }
end

T.test('布局：左右与上下混合开门时自动立板、自动层板可同时存在，按立板优先切割') do
  space = T.layout_space(764.0, 1600.0)
  p = T.overlay_params(space, cols: 3, rows: 3)
  # 行0、行1 左右开触发列 1 处自动立板；行1 的 down 触发层板边界 0。
  p['openings'] = [
    %w[left right left],
    %w[down right down],
    %w[left right left]
  ]
  lay = SuDoor::Layout.compute(space, p)
  T.assert(lay[:ok], lay[:errors].join('；'))
  T.assert_equal('divider', lay[:summary][:priority])
  T.assert_equal([false, true], lay[:summary][:auto_dividers])
  T.assert_equal([false, true], lay[:summary][:auto_shelves])
  T.assert_equal(1, lay[:summary][:counts][:dividers])
  T.assert_equal(2, lay[:summary][:counts][:shelves]) # 层板被立板截成左右两段
end

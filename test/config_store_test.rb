# frozen_string_literal: true

require 'tmpdir'
require_relative 'test_helper'
require_relative '../su_door/host/config_store'
require_relative '../su_door/core/session'

SAMPLE_PREFS = SuDoor::Params.config(SuDoor::Params.defaults).freeze

T.test('配置：空存储返回空默认值与空列表') do
  store = SuDoorMemoryStore.new
  T.assert_equal([], SuDoor::ConfigStore.config_names(store: store))
  T.assert_equal(nil, SuDoor::ConfigStore.load_config('不存在', store: store))
end

T.test('配置：保存、列举、加载、覆盖与删除命名配置') do
  store = SuDoorMemoryStore.new
  res = SuDoor::ConfigStore.save_config('  标准 外盖  ', SAMPLE_PREFS, store: store)
  T.assert(res[:ok], res[:error].to_s)
  T.assert_equal('标准 外盖', res[:name])
  T.assert_equal(['标准 外盖'], res[:names])
  T.assert_equal(SAMPLE_PREFS, SuDoor::ConfigStore.load_config('标准 外盖', store: store))
  T.assert_equal(SAMPLE_PREFS, SuDoor::ConfigStore.load_config('标准 外盖 ', store: store))

  changed = SAMPLE_PREFS.merge('offset' => 4)
  T.assert(SuDoor::ConfigStore.save_config('标准 外盖', changed, store: store)[:confirm])
  T.assert_equal(SAMPLE_PREFS, SuDoor::ConfigStore.load_config('标准 外盖', store: store))
  res2 = SuDoor::ConfigStore.save_config('标准 外盖', changed, overwrite: true, store: store)
  T.assert(res2[:ok])
  T.assert_equal(4, SuDoor::ConfigStore.load_config('标准 外盖', store: store)['offset'])

  SuDoor::ConfigStore.save_config('内嵌', SAMPLE_PREFS.merge('offset' => -18), store: store)
  T.assert_equal(['内嵌', '标准 外盖'], SuDoor::ConfigStore.config_names(store: store))

  del = SuDoor::ConfigStore.delete_config('内嵌', store: store)
  T.assert(del[:ok])
  T.assert_equal(['标准 外盖'], del[:names])
  T.assert_equal(nil, SuDoor::ConfigStore.load_config('内嵌', store: store))

  del2 = SuDoor::ConfigStore.delete_config('内嵌', store: store)
  T.assert(!del2[:ok])
  T.assert_equal('未找到该配置', del2[:error])
end

T.test('配置：空名称拒绝保存，过长名称被截断到 30 字符') do
  store = SuDoorMemoryStore.new
  blank = SuDoor::ConfigStore.save_config("   \t ", SAMPLE_PREFS, store: store)
  T.assert(!blank[:ok])
  T.assert_equal('请输入配置名称', blank[:error])
  T.assert_equal([], SuDoor::ConfigStore.config_names(store: store))

  long_name = '柜' * 40
  res = SuDoor::ConfigStore.save_config(long_name, SAMPLE_PREFS, store: store)
  T.assert(res[:ok])
  T.assert_equal(30, res[:name].length)
  T.assert_equal('柜' * 30, SuDoor::ConfigStore.config_names(store: store).first)
end

T.test('配置：配置损坏时回退为空哈希') do
  store = SuDoorMemoryStore.new
  store.corrupt(SuDoor::SECTION, SuDoor::ConfigStore::KEY_CONFIGS, '["不是对象"]')
  T.assert_equal({}, SuDoor::ConfigStore.configs(store: store))
  T.assert_raises(IOError) { SuDoor::ConfigStore.save_config('新配置', SAMPLE_PREFS, store: store) }
  T.assert_equal('["不是对象"]', store.read('su-door', 'configs', nil))
end

T.test('配置持久化失败明确报错') do
  store = SuDoorMemoryStore.new
  store.define_singleton_method(:write) { |_section, _key, _value| false }
  T.assert_raises(IOError) { SuDoor::ConfigStore.save_config('测试', SAMPLE_PREFS, store: store) }
  T.assert_equal([], SuDoor::ConfigStore.config_names(store: store))
end

T.test('配置：FileStore 真实文件读写并输出格式化 JSON') do
  Dir.mktmpdir do |dir|
    path = File.join(dir, 'configs.json')
    store = SuDoor::ConfigStore::FileStore.new(path)
    T.assert_equal({}, store.read(SuDoor::SECTION, SuDoor::ConfigStore::KEY_CONFIGS, nil))
    T.assert_equal([], SuDoor::ConfigStore.config_names(store: store))

    res = SuDoor::ConfigStore.save_config('标准 外盖', SAMPLE_PREFS, store: store)
    T.assert(res[:ok], res[:error].to_s)
    T.assert_equal(SAMPLE_PREFS, SuDoor::ConfigStore.load_config('标准 外盖', store: store))
    raw = File.read(path, encoding: 'UTF-8')
    T.assert_equal(JSON.pretty_generate(JSON.parse(raw)), raw)
    T.assert(!File.exist?("#{path}.tmp"))

    changed = SAMPLE_PREFS.merge('offset' => 4)
    T.assert(SuDoor::ConfigStore.save_config('标准 外盖', changed, overwrite: true, store: store)[:ok])
    T.assert_equal(4, SuDoor::ConfigStore.load_config('标准 外盖', store: store)['offset'])
    T.assert(!File.exist?("#{path}.tmp"))
  end
end

T.test('配置：FileStore 默认路径位于插件目录') do
  expected = File.expand_path('../configs.json', File.join(__dir__, '..', 'su_door', 'host'))
  T.assert_equal(expected, SuDoor::ConfigStore::FileStore::DEFAULT_PATH)
end

T.test('配置：FileStore 损坏 JSON 拒绝覆盖写回并保留原文件') do
  Dir.mktmpdir do |dir|
    path = File.join(dir, 'configs.json')
    store = SuDoor::ConfigStore::FileStore.new(path)
    File.open(path, 'w:UTF-8') { |file| file.write('{ "broken": ') }
    T.assert_equal({}, SuDoor::ConfigStore.configs(store: store))
    T.assert_raises(IOError) { SuDoor::ConfigStore.save_config('新配置', SAMPLE_PREFS, store: store) }
    T.assert_equal('{ "broken": ', File.read(path, encoding: 'UTF-8'))
    T.assert(!File.exist?("#{path}.tmp"))
  end
end

T.test('配置：默认存储使用插件专属 section 并读写 JSON') do
  calls = []
  fake = Object.new
  fake.define_singleton_method(:read) { |section, key, default| calls << [:read, section, key, default]; nil }
  fake.define_singleton_method(:write) { |section, key, value| calls << [:write, section, key, value] }
  SuDoor::ConfigStore.save_config('测试', { 'offset' => 2 }, store: fake)
  T.assert_equal([:write, 'su-door', 'configs'], calls.last.first(3))
  T.assert_equal({ '测试' => SAMPLE_PREFS.merge('offset' => 2) }, JSON.parse(calls.last.last))
end

T.test('三套内置配置受保护，加载副本可独立修改') do
  store = SuDoorMemoryStore.new
  expected = { '全盖 18mm' => [18, 0], '半盖 9mm' => [9, 0], '内嵌门板' => [0, -18] }
  T.assert_equal(expected.keys, SuDoor::ConfigStore::PRESETS.keys)
  expected.each do |name, (extension, offset)|
    config = SuDoor::ConfigStore.load_config(name, store: store)
    T.assert_equal([18, offset, 2, 2], config.values_at('door_thickness', 'offset', 'horizontal_gap', 'vertical_gap'))
    T.assert_equal(SuDoor::Params.sides(extension), config['extension'])
    T.assert_equal(SuDoor::Params.sides(2), config['gap'])
    T.assert(!SuDoor::ConfigStore.save_config(" #{name} ", SAMPLE_PREFS, overwrite: true, store: store)[:ok])
    T.assert(!SuDoor::ConfigStore.delete_config(name, store: store)[:ok])
    config['extension']['left'] = 99
    T.assert_equal(extension, SuDoor::ConfigStore.load_config(name, store: store)['extension']['left'])
    T.assert_raises(FrozenError) { SuDoor::ConfigStore::PRESETS[name]['gap']['left'] = 0 }
  end
  T.assert_equal(nil, store.read('su-door', 'configs', nil))
end

T.test('旧外框、内空和内嵌自定义配置按实际延伸与门背位置只读迁移') do
  store = SuDoorMemoryStore.new
  extension = { 'left' => 3, 'right' => 9, 'top' => 0, 'bottom' => -2 }
  old = SAMPLE_PREFS.merge('mount' => 'overlay', 'extension' => extension, 'offset' => -3, 'door_thickness' => 21)
  raw = JSON.generate(
    '外框' => old.merge('basis' => 'outer'),
    '内空' => old.merge('basis' => 'opening'),
    '内嵌' => old.merge('basis' => 'opening', 'mount' => 'inset'),
    '早期' => old.merge('mount' => 'inset', 'inset_depth' => 26,
                       'gap' => { 'left' => 1, 'right' => 4, 'top' => 3, 'bottom' => 5 })
  )
  store.corrupt('su-door', 'configs', raw)
  %w[外框 内空].each do |name|
    config = SuDoor::ConfigStore.load_config(name, store: store)
    T.assert_equal(extension, config['extension'])
    T.assert_equal(-3, config['offset'])
    T.assert_equal(SuDoor::Params::CONFIG_KEYS.sort, config.keys.sort)
  end
  inset = SuDoor::ConfigStore.load_config('内嵌', store: store)
  T.assert_equal(SuDoor::Params.sides(0), inset['extension'])
  T.assert_equal(-24, inset['offset'])
  session = SuDoor::Session.new(T.region)
  T.assert(session.apply('type' => 'apply_config', 'config' => inset)['ok'])
  T.assert_equal([-24, -3], session.state['layout']['bounds'].values_at('z0', 'z1'))
  early = SuDoor::ConfigStore.load_config('早期', store: store)
  T.assert_equal([-26, 2.5, 4], early.values_at('offset', 'vertical_gap', 'horizontal_gap'))
  T.assert_equal(raw, store.read('su-door', 'configs', nil))
end

T.test('只保存正交实值，非法旧配置不改原存储') do
  store = SuDoorMemoryStore.new
  prefs = SuDoor::Params.defaults.merge('cols' => 5, 'blank_bottom' => 50, 'offset' => '−18 / 2', 'locks' => [1])
  T.assert(SuDoor::ConfigStore.save_config('测试', prefs, store: store)[:ok])
  raw = store.read('su-door', 'configs', nil)
  T.assert_equal(SAMPLE_PREFS.merge('offset' => -9), JSON.parse(raw)['测试'])
  T.assert_raises(SuDoor::Rejected) do
    SuDoor::ConfigStore.save_config('未知', prefs.merge('mount' => 'unknown'), store: store)
  end
  T.assert_equal(raw, store.read('su-door', 'configs', nil))
end

T.test('应用配置保留网格、开向、留空和锁，跨轴冲突整体回退') do
  session = SuDoor::Session.new(T.region)
  T.assert(T.set(session, 'rows', 2)['ok'])
  T.assert(T.set(session, 'blank_top', -10)['ok'])
  T.assert(session.apply('type' => 'lock', 'axis' => 'row', 'index' => 1)['ok'])
  T.assert(session.apply('type' => 'opening', 'id' => '1-1', 'opening' => 'up')['ok'])
  preset = SuDoor::ConfigStore::PRESETS['半盖 9mm']
  T.assert(session.apply('type' => 'apply_config', 'config' => preset)['ok'])
  before = session.state
  T.assert_equal([2, 2, -10], before['params'].values_at('cols', 'rows', 'blank_top'))
  T.assert_equal('up', before['layout']['doors'].first['opening'])
  T.assert_equal([false, true], before['layout']['locks']['row'])
  T.assert_equal(362, before['layout']['heights'].last)
  conflict = SAMPLE_PREFS.merge('horizontal_gap' => 400)
  result = session.apply('type' => 'apply_config', 'config' => conflict)
  T.assert(!result['ok'])
  T.assert_equal(36, result['error']['delta_mm'])
  T.assert(session.state.equal?(before))
end

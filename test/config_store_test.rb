# frozen_string_literal: true

require_relative 'test_helper'
require_relative '../su_door/config_store'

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

SAMPLE_PREFS = {
  'cols' => 3, 'rows' => 2, 'blank_top' => 100.0, 'blank_bottom' => 0.0,
  'mount' => 'overlay', 'inset_depth' => 18.0,
  'extension' => { 'top' => 18.0, 'right' => 18.0, 'bottom' => 18.0, 'left' => 18.0 },
  'gap' => { 'top' => 2.0, 'right' => 2.0, 'bottom' => 2.0, 'left' => 2.0 },
  'door_thickness' => 18.0, 'divider_thickness' => 18.0, 'divider_depth' => 550.0,
  'smart_depth' => true,
  'edge_band_door' => { 'top' => 1.0, 'right' => 1.0, 'bottom' => 1.0, 'left' => 1.0 },
  'edge_band_board' => { 'top' => 1.0, 'right' => 1.0, 'bottom' => 1.0, 'left' => 1.0 }
}.freeze

T.test('配置：空存储返回空默认值与空列表') do
  store = SuDoorMemoryStore.new
  T.assert_equal({}, SuDoor::ConfigStore.load_last_preferences(store: store))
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

  changed = SAMPLE_PREFS.merge('cols' => 4)
  res2 = SuDoor::ConfigStore.save_config('标准 外盖', changed, store: store)
  T.assert(res2[:ok])
  T.assert_equal(4, SuDoor::ConfigStore.load_config('标准 外盖', store: store)['cols'])

  SuDoor::ConfigStore.save_config('内嵌', SAMPLE_PREFS.merge('mount' => 'inset'), store: store)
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

T.test('配置：上次参数记忆可读写，配置损坏时回退为空哈希') do
  store = SuDoorMemoryStore.new
  SuDoor::ConfigStore.save_last_preferences(SAMPLE_PREFS, store: store)
  T.assert_equal(SAMPLE_PREFS, SuDoor::ConfigStore.load_last_preferences(store: store))

  store.corrupt(SuDoor::SECTION, SuDoor::ConfigStore::KEY_LAST, '{坏掉的 JSON')
  T.assert_equal({}, SuDoor::ConfigStore.load_last_preferences(store: store))
  store.corrupt(SuDoor::SECTION, SuDoor::ConfigStore::KEY_CONFIGS, '["不是对象"]')
  T.assert_equal({}, SuDoor::ConfigStore.configs(store: store))
end

T.test('配置：默认存储使用插件专属 section 并读写 JSON') do
  calls = []
  fake = Object.new
  fake.define_singleton_method(:read) { |section, key, default| calls << [:read, section, key, default]; nil }
  fake.define_singleton_method(:write) { |section, key, value| calls << [:write, section, key, value] }
  SuDoor::ConfigStore.save_config('测试', { 'cols' => 2 }, store: fake)
  T.assert_equal([:write, 'su-door', 'configs', '{"测试":{"cols":2}}'], calls.last)
end

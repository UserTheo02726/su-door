# frozen_string_literal: true

require 'json'
require_relative '../version'
require_relative '../core/params'

module SuDoor
  # 配置存储：通过 Sketchup.read_default / write_default 持久化到插件专属 section。
  # store 可注入（测试使用内存实现），避免测试读写用户真实首选项。
  module ConfigStore
    KEY_CONFIGS = 'configs'
    MAX_NAME_LENGTH = 30
    PRESETS = {
      '全盖 18mm' => Params.preset(18.0),
      '半盖 9mm' => Params.preset(9.0),
      '内嵌门板' => Params.preset(0.0, -18.0)
    }.freeze

    class SketchupStore
      def read(section, key, default)
        Sketchup.read_default(section, key, default)
      end

      def write(section, key, value)
        Sketchup.write_default(section, key, value)
      end
    end

    @default_store = SketchupStore.new

    class << self
      attr_reader :default_store
    end

    module_function

    def configs(store: default_store, for_update: false)
      raw = store.read(SECTION, KEY_CONFIGS, nil)
      return {} if raw.nil? || raw.to_s.strip.empty?

      parsed = JSON.parse(raw)
      raise JSON::ParserError unless parsed.is_a?(Hash)

      parsed
    rescue JSON::ParserError, TypeError
      # 不能把损坏的配置库当作空库写回，否则一次保存就会覆盖旧配置。
      raise IOError, '配置库损坏，无法写入' if for_update

      warn '[su-door] 配置库格式无效'
      {}
    end

    def config_names(store: default_store)
      (configs(store: store).keys - PRESETS.keys).sort
    end

    def save_config(name, prefs, overwrite: false, store: default_store)
      clean = normalize_name(name)
      return { ok: false, error: '请输入配置名称' } if clean.empty?
      return { ok: false, error: '请使用与内置配置不同的名称' } if PRESETS.key?(clean)

      all = configs(store: store, for_update: true)
      return { ok: false, confirm: true, name: clean } if all.key?(clean) && !overwrite

      all[clean] = Params.read_config(prefs)
      write_json(KEY_CONFIGS, all, store: store)
      { ok: true, name: clean, names: (all.keys - PRESETS.keys).sort }
    end

    def delete_config(name, store: default_store)
      key = normalize_name(name)
      return { ok: false, error: '内置配置不可删除' } if PRESETS.key?(key)

      all = configs(store: store, for_update: true)
      removed = !all.delete(key).nil?
      write_json(KEY_CONFIGS, all, store: store) if removed
      { ok: removed, name: key, names: (all.keys - PRESETS.keys).sort, error: removed ? nil : '未找到该配置' }
    end

    def load_config(name, store: default_store)
      key = normalize_name(name)
      raw = PRESETS.fetch(key) { configs(store: store)[key] }
      Params.read_config(raw) unless raw.nil?
    end

    def normalize_name(name)
      name.to_s.strip.gsub(/\s+/, ' ')[0, MAX_NAME_LENGTH].to_s
    end

    # ---- 内部辅助 ----

    def write_json(key, value, store:)
      success = store.write(SECTION, key, JSON.generate(value))
      raise IOError, '配置写入失败' unless success
    end
  end
end

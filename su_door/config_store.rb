# frozen_string_literal: true

require 'json'
require_relative 'version'

module SuDoor
  # 配置存储：通过 Sketchup.read_default / write_default 持久化到插件专属 section。
  # store 可注入（测试使用内存实现），避免测试读写用户真实首选项。
  module ConfigStore
    KEY_LAST = 'last_params'
    KEY_CONFIGS = 'configs'
    MAX_NAME_LENGTH = 30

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

    def load_last_preferences(store: default_store)
      load_json(KEY_LAST, {}, store: store)
    end

    def save_last_preferences(prefs, store: default_store)
      write_json(KEY_LAST, prefs, store: store)
    end

    def configs(store: default_store)
      load_json(KEY_CONFIGS, {}, store: store)
    end

    def config_names(store: default_store)
      configs(store: store).keys.sort
    end

    def save_config(name, prefs, store: default_store)
      clean = normalize_name(name)
      return { ok: false, error: '请输入配置名称' } if clean.empty?

      all = configs(store: store)
      all[clean] = prefs
      write_json(KEY_CONFIGS, all, store: store)
      { ok: true, name: clean, names: all.keys.sort }
    end

    def delete_config(name, store: default_store)
      key = normalize_name(name)
      all = configs(store: store)
      removed = !all.delete(key).nil?
      write_json(KEY_CONFIGS, all, store: store)
      { ok: removed, name: key, names: all.keys.sort, error: removed ? nil : '未找到该配置' }
    end

    def load_config(name, store: default_store)
      configs(store: store)[normalize_name(name)]
    end

    def normalize_name(name)
      name.to_s.strip.gsub(/\s+/, ' ')[0, MAX_NAME_LENGTH].to_s
    end

    # ---- 内部辅助 ----

    def load_json(key, fallback, store:)
      raw = store.read(SECTION, key, nil)
      return fallback if raw.nil? || raw.to_s.strip.empty?

      parsed = JSON.parse(raw)
      parsed.is_a?(Hash) ? parsed : fallback
    rescue JSON::ParserError => e
      # 配置损坏时回退到默认值，同时留下日志便于排查，不静默吞掉错误。
      warn "[su-door] 配置 #{key} 解析失败：#{e.message}"
      fallback
    end

    def write_json(key, value, store:)
      store.write(SECTION, key, JSON.generate(value))
    end
  end
end

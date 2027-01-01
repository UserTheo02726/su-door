# frozen_string_literal: true

require 'json'
require_relative '../version'
require_relative '../core/params'

module SuDoor
  # 配置存储：默认以插件目录下的独立 JSON 文件持久化。
  # store 可注入（测试使用内存或临时文件实现），避免测试操作用户真实配置。
  module ConfigStore
    KEY_CONFIGS = 'configs'
    MAX_NAME_LENGTH = 30
    PRESETS = {
      '全盖 18mm' => Params.preset(18.0),
      '半盖 9mm' => Params.preset(9.0),
      '内嵌门板' => Params.preset(0.0, -18.0)
    }.freeze

    class FileStore
      DEFAULT_PATH = File.expand_path('../configs.json', __dir__)

      attr_reader :path

      def initialize(path = DEFAULT_PATH)
        @path = path
      end

      def read(_section, _key, _default = nil)
        return {} unless File.exist?(path)

        raw = File.read(path, encoding: 'UTF-8')
        return {} if raw.strip.empty?

        parsed = JSON.parse(raw)
        raise JSON::ParserError, '配置库格式无效' unless parsed.is_a?(Hash)

        parsed
      end

      def write(_section, _key, value)
        payload = value.is_a?(String) ? JSON.parse(value) : value
        raise TypeError, '配置内容必须是对象' unless payload.is_a?(Hash)

        temp_path = "#{path}.tmp"
        begin
          File.open(temp_path, 'wb:UTF-8') { |file| file.write(JSON.pretty_generate(payload)) }
          File.rename(temp_path, path)
          true
        rescue SystemCallError, IOError
          File.delete(temp_path) if File.exist?(temp_path)
          false
        end
      rescue JSON::ParserError, TypeError
        false
      end
    end

    @default_store = FileStore.new

    class << self
      attr_reader :default_store
    end

    module_function

    def configs(store: default_store, for_update: false)
      raw = store.read(SECTION, KEY_CONFIGS, nil)
      return {} if raw.nil?
      return raw if raw.is_a?(Hash)
      return {} if raw.to_s.strip.empty?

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

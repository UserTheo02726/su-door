# frozen_string_literal: true

# su-door 柜子门板生成插件入口：注册 SketchUp 扩展，具体命令在 su_door/main.rb 中装配。
require 'sketchup.rb'
require 'extensions.rb'
require_relative 'su_door/version'

unless file_loaded?(__FILE__)
  extension = SketchupExtension.new(SuDoor::EXTENSION_NAME, File.join(__dir__, 'su_door', 'main.rb'))
  extension.version = SuDoor::VERSION
  extension.creator = 'su-door'
  extension.copyright = 'Copyright su-door contributors'
  extension.description = '柜子门板生成：拾取画板区域后按参数生成门板、立板与层板，支持预览、配置保存与单步撤销。'
  Sketchup.register_extension(extension, true)
  file_loaded(__FILE__)
end

# frozen_string_literal: true

# 开发期加载脚本（不向 SketchUp Plugins 目录写入文件）：
# 在 SketchUp 的 Ruby 控制台执行
#   load 'D:/path/to/su-door/tools/dev_load.rb'
# 即可从当前工作区加载插件，菜单入口位于「扩展 → su-door 柜体门板」。
# 修改源码后重启 SketchUp 再执行本命令，或手动 load 对应模块文件以刷新实现。
root = File.expand_path('..', __dir__)
load File.join(root, 'su_door.rb')
# 某些 SketchUp 版本只把扩展登记为“启动时加载”而不在当前会话立即加载，这里兜底加载主程序。
unless defined?(SuDoor::Main) && SuDoor::Main.setup?
  load File.join(root, 'su_door', 'main.rb')
end
puts "[su-door] 已从工作区加载 v#{SuDoor::VERSION}：扩展 → #{SuDoor::Main::COMMAND_NAME}"

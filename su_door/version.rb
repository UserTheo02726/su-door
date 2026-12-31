# frozen_string_literal: true

module SuDoor
  VERSION = '0.1.0'
  EXTENSION_NAME = 'su-door 柜门生成'
  SECTION = 'su-door'

  # SketchUp 内部单位为英寸，界面与计算层统一使用毫米。
  MM_PER_INCH = 25.4

  def self.mm_to_inch(mm)
    mm.to_f / MM_PER_INCH
  end

  def self.inch_to_mm(inch)
    inch.to_f * MM_PER_INCH
  end

  def self.round_mm(value, digits = 2)
    value.to_f.round(digits)
  end

  # 不使用 Array#sum：部分第三方 SketchUp 插件会以有缺陷的实现覆盖它（空数组或带块调用返回 nil），
  # 这里用 inject 保证在任何插件环境下结果稳定。
  def self.total(values)
    values.inject(0.0) { |acc, value| acc + value.to_f }
  end

  # 毫米数值的紧凑显示（最多 1 位小数，去掉多余的 .0）。
  def self.format_mm(value, digits = 1)
    text = format("%.#{digits}f", value.to_f.round(digits))
    text.sub(/\.?0+\z/, '')
  end
end

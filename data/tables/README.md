# 六十甲子农历表来源

## 数据边界

- 模板起点：1984-02-02，即甲子年正月初一；
- 模板终点：2044-01-30之前，即⁃癸亥年最后一日；
- 合计：60年、742个农历月、21912天；
- 2044年正月初一只用于确定最后一个农历月的结束边界，不属于模板内容。

## 权威来源

原始逐日数据来自香港天文台「公曆與農曆日期對照表」纯文字版：

- 索引：<https://www.hko.gov.hk/tc/gts/time/conversion1_text.htm>
- 年表地址格式：`https://www.hko.gov.hk/tc/gts/time/calendar/text/files/T{year}c.txt`
- 生成输入范围：`T1984c.txt` 至 `T2044c.txt`。

项目不保存或发布这些原始逐日文件，只纳入由月界提取得到的项目历法表。

## 生成与校验

生成工具：`tools/generate_calendar_tables.ps1`。工具会验证每个公历年的逐日记录数、每个农历月的29/30日边界、每年12/13个月和61个新年边界。

当前生成结果的 SHA-256：

```text
calendar_years.csv  52BEC27E2718504B81DDC67A640C9008DEA85498FFD7ACB73EC6937CB49B2BD9
calendar_months.csv C35A0465ACE845ADEE155FF9107D2317E9B7CFF95661CE48AEDDCE700205DC97
```

运行时还会再次校验干支顺序、月序、闰月结构、月长、总月数和总天数；任一错误都会使模拟会话拒绝初始化。

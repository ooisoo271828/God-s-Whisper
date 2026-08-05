const MODEL_DATA = {
  generated_at: '2026-07-31',
  summary: [
    {key:'total_population', value:40, unit:'人', desc:'世界总人口'},
    {key:'territory_cells', value:12, unit:'格', desc:'领地总格数'},
    {key:'yearly_rice_supply', value:1800.0, unit:'仙稻/年', desc:'年仙稻产出（领地+资源点）'},
    {key:'yearly_qi_supply', value:566.0, unit:'仙炁/年', desc:'年仙炁产出'},
    {key:'yearly_rice_demand', value:960.0, unit:'仙稻/年', desc:'年仙稻需求（修炼口粮）'},
    {key:'yearly_qi_demand', value:300.0, unit:'仙炁/年', desc:'年仙炁需求（突破耗材）'},
    {key:'rice_gap', value:840.0, unit:'仙稻/年', desc:'仙稻供需缺口（+盈余/-缺口）'},
    {key:'qi_gap', value:266.0, unit:'仙炁/年', desc:'仙炁供需缺口'},
    {key:'target_rich_ratio', value:0.3, unit:'', desc:'期望丰富比例'},
    {key:'target_enough_ratio', value:0.4, unit:'', desc:'期望够用比例'},
    {key:'target_scarce_ratio', value:0.3, unit:'', desc:'期望不够用比例'},
  ],
  realms: [
    {rank:0, realm:'胎息', population:16, initial_progress:2000.0, years_to_cap:13.2, yearly_rice_cost_per_person:24.0},
    {rank:1, realm:'练气', population:12, initial_progress:4000.0, years_to_cap:9.9, yearly_rice_cost_per_person:24.0},
    {rank:2, realm:'筑基', population:8, initial_progress:6000.0, years_to_cap:6.6, yearly_rice_cost_per_person:24.0},
    {rank:3, realm:'紫府', population:4, initial_progress:8000.0, years_to_cap:3.3, yearly_rice_cost_per_person:24.0},
  ],
};

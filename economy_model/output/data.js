const MODEL_DATA = {
  summary: [
    {key:'total_population', value:40, unit:'人', desc:'世界总人口'},
    {key:'territory_cells', value:12, unit:'格', desc:'领地总格数'},
    {key:'yearly_rice_supply', value:2891.0, unit:'仙稻/年', desc:'年仙稻产出（领地+资源点）'},
    {key:'yearly_rice_supply_territory', value:1440.0, unit:'仙稻/年', desc:'其中领地'},
    {key:'yearly_rice_supply_nodes', value:1451.0, unit:'仙稻/年', desc:'其中野外资源点（含采集率）'},
    {key:'yearly_qi_supply', value:1017.0, unit:'仙炁/年', desc:'年仙炁产出'},
    {key:'yearly_qi_supply_nodes', value:571.0, unit:'仙炁/年', desc:'其中野外资源点'},
    {key:'yearly_rice_demand', value:960.0, unit:'仙稻/年', desc:'年仙稻需求（修炼口粮）'},
    {key:'yearly_qi_demand', value:210.0, unit:'仙炁/年', desc:'年仙炁需求（小节点+大境界突破）'},
    {key:'rice_gap', value:1931.0, unit:'仙稻/年', desc:'仙稻供需缺口（+盈余/-缺口）'},
    {key:'qi_gap', value:808.0, unit:'仙炁/年', desc:'仙炁供需缺口'},
  ],
  realms: [
    {rank:0, realm:'胎息', population:14, substage_requirements:[1000.0, 2000.0, 3000.0], realm_break_progress:6000.0, fail_rate:0.2, expected_total_progress:12450.0, years_to_full:20.5, yearly_rice_cost_per_person:24.0, substage_qi_costs:[0.0, 10.0, 20.0], realm_break_qi_cost:0.0},
    {rank:1, realm:'练气', population:12, substage_requirements:[1500.0, 3000.0, 4500.0], realm_break_progress:9000.0, fail_rate:0.3, expected_total_progress:19543.0, years_to_full:32.1, yearly_rice_cost_per_person:24.0, substage_qi_costs:[20.0, 30.0, 40.0], realm_break_qi_cost:100.0},
    {rank:2, realm:'筑基', population:8, substage_requirements:[2500.0, 5000.0, 7500.0], realm_break_progress:15000.0, fail_rate:0.4, expected_total_progress:35000.0, years_to_full:57.5, yearly_rice_cost_per_person:24.0, substage_qi_costs:[40.0, 60.0, 80.0], realm_break_qi_cost:300.0},
    {rank:3, realm:'紫府', population:6, substage_requirements:[4000.0, 8000.0, 12000.0], realm_break_progress:24000.0, fail_rate:0.5, expected_total_progress:62400.0, years_to_full:102.6, yearly_rice_cost_per_person:24.0, substage_qi_costs:[80.0, 120.0, 160.0], realm_break_qi_cost:600.0},
  ],
  nodes: [
    {tier:'A', node_count:2, gather_rate:0.9, capacity:3, yearly_rice:585.0, yearly_qi:234.0},
    {tier:'B', node_count:3, gather_rate:0.7, capacity:3, yearly_rice:491.0, yearly_qi:197.0},
    {tier:'C', node_count:4, gather_rate:0.6, capacity:3, yearly_rice:374.0, yearly_qi:140.0},
  ],
};

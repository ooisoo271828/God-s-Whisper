param(
	[string]$OutputPath = (Join-Path $PSScriptRoot '..\data\scenarios\m1_default.json')
)

$ErrorActionPreference = 'Stop'
$utf8NoBom = New-Object System.Text.UTF8Encoding($false)
$cells = [System.Collections.Generic.List[object]]::new()
$locations = [System.Collections.Generic.List[object]]::new()
$routes = [System.Collections.Generic.List[object]]::new()
$characters = [System.Collections.Generic.List[object]]::new()

function Get-CellId([int]$X, [int]$Y) { return "cell_x$($X)_y$($Y)" }
function Get-AnchorId([int]$X, [int]$Y) { return "location_cell_x$($X)_y$($Y)_anchor" }

function Get-StableHashBytes([string]$Value) {
	$sha256 = [Security.Cryptography.SHA256]::Create()
	try {
		return ,$sha256.ComputeHash([Text.Encoding]::UTF8.GetBytes($Value))
	}
	finally {
		$sha256.Dispose()
	}
}

function Get-DecisionProfile {
	param(
		[string]$Id, [int]$BirthYearOffset, [string]$PathId,
		[AllowNull()][string]$OrganizationId
	)
	$hash = Get-StableHashBytes $Id
	$base = [ordered]@{
		risk_taking = 20 + ($hash[0] % 61)
		ambition = 20 + ($hash[1] % 61)
		time_preference = 20 + ($hash[2] % 61)
		promise_keeping = 20 + ($hash[3] % 61)
		harm_attitude = 20 + ($hash[4] % 61)
		suspicion = 20 + ($hash[5] % 61)
	}
	$managerIds = @(
		'character_shen_hengyue', 'character_liu_hanzhang',
		'character_huo_xuanlie', 'character_yun_zhiwei'
	)
	if ($managerIds -contains $Id) {
		$lifeAxisId = 'life_axis_strengthen_organization'
		$goalTypeId = 'goal_type_strengthen_organization'
	}
	elseif ([string]::IsNullOrEmpty($OrganizationId)) {
		$lifeAxisId = 'life_axis_seek_freedom'
		$goalTypeId = 'goal_type_explore_world'
	}
	elseif ($BirthYearOffset -le -140) {
		$lifeAxisId = 'life_axis_support_juniors'
		$goalTypeId = 'goal_type_support_juniors'
	}
	elseif ($PathId -eq 'path_liuyun_talisman') {
		$lifeAxisId = 'life_axis_pursue_knowledge'
		$goalTypeId = 'goal_type_accumulate_knowledge'
	}
	elseif ($base.ambition -le 28) {
		$lifeAxisId = 'life_axis_preserve_stability'
		$goalTypeId = 'goal_type_preserve_stable_life'
	}
	else {
		$lifeAxisId = 'life_axis_self_ascension'
		$goalTypeId = 'goal_type_advance_cultivation'
	}
	return [ordered]@{
		personality_base = $base
		life_axis_id = $lifeAxisId
		initial_goal_type_id = $goalTypeId
		next_life_review_year_index = 1 + ($hash[6] % 10)
		next_life_review_month_sequence = 1 + ($hash[7] % 12)
	}
}

$owners = @{
	'2,0' = 'organization_taiheng'; '1,1' = 'organization_taiheng';
	'2,1' = 'organization_taiheng'; '3,1' = 'organization_taiheng'; '2,2' = 'organization_taiheng';
	'0,5' = 'organization_qinglan'; '1,5' = 'organization_qinglan'; '1,6' = 'organization_qinglan';
	'6,3' = 'organization_chixiao'; '6,4' = 'organization_chixiao'; '7,4' = 'organization_chixiao';
	'4,6' = 'organization_liuyun'
}
$rich = @{}
foreach ($key in @('2,1','3,1','1,5','6,4','4,6','4,4','0,2','2,7','5,6','6,6','3,4','5,2','7,7')) { $rich[$key] = $true }
$normal = @{}
foreach ($key in @('1,1','2,2','1,6','7,4','3,3','4,2','3,6','5,4','0,0','1,0','3,0','4,0','5,0','6,0','7,0','0,1','4,1','5,1','6,1')) { $normal[$key] = $true }

for ($y = 0; $y -lt 8; $y++) {
	for ($x = 0; $x -lt 8; $x++) {
		$key = "$x,$y"
		$abundance = if ($rich.ContainsKey($key)) { 'rich' } elseif ($normal.ContainsKey($key)) { 'normal' } else { 'poor' }
		$owner = if ($owners.ContainsKey($key)) { $owners[$key] } else { $null }
		$cells.Add([ordered]@{
			cell_id = Get-CellId $x $y
			x = $x
			y = $y
			display_name = "($x,$y)仙尺格"
			abundance_tier = $abundance
			owner_organization_id = $owner
		})
		$locations.Add([ordered]@{
			location_id = Get-AnchorId $x $y
			cell_id = Get-CellId $x $y
			location_type = 'travel_anchor'
			display_name = "($x,$y)旅行锚点"
			is_primary = $true
			content_tags = @()
		})
	}
}

for ($y = 0; $y -lt 8; $y++) {
	for ($x = 0; $x -lt 8; $x++) {
		if ($x -lt 7) {
			$routes.Add([ordered]@{
				route_id = "route_cell_x$($x)_y$($y)_to_cell_x$($x + 1)_y$($y)"
				from_location_id = Get-AnchorId $x $y
				to_location_id = Get-AnchorId ($x + 1) $y
				distance_units = 1000
				bidirectional = $true
			})
		}
		if ($y -lt 7) {
			$routes.Add([ordered]@{
				route_id = "route_cell_x$($x)_y$($y)_to_cell_x$($x)_y$($y + 1)"
				from_location_id = Get-AnchorId $x $y
				to_location_id = Get-AnchorId $x ($y + 1)
				distance_units = 1000
				bidirectional = $true
			})
		}
	}
}

$specialLocations = @(
	@('location_taiheng_gate',2,1,'organization_base','天衡山门',@('organization_taiheng')),
	@('location_qinglan_valley',1,5,'organization_base','青岚药谷',@('organization_qinglan')),
	@('location_chixiao_fort',6,4,'organization_base','赤炉城寨',@('organization_chixiao')),
	@('location_liuyun_temple',4,6,'organization_base','栖云旧观',@('organization_liuyun')),
	@('location_four_way_post',3,3,'travel_anchor','四方驿',@('travel_anchor')),
	@('location_cloudbreak_pass',4,2,'travel_anchor','断云关',@('travel_anchor')),
	@('location_south_marsh_market',3,6,'travel_anchor','南泽集',@('travel_anchor')),
	@('location_mirror_river_ferry',5,4,'travel_anchor','镜河渡',@('travel_anchor')),
	@('location_sunken_wood_ruin',4,4,'ruin','沉木遗府',@('future_qingmu_zifu')),
	@('location_xuansha_mine',0,2,'resource_site','玄砂矿窟',@('future_resource','future_challenge')),
	@('location_burning_wind_platform',7,1,'challenge_site','焚风台',@('future_challenge')),
	@('location_hanyuan_pool',2,7,'resource_site','寒渊潭',@('future_hanyuan_path'))
)
foreach ($item in $specialLocations) {
	$id = [string]$item[0]; $x = [int]$item[1]; $y = [int]$item[2]
	$locations.Add([ordered]@{
		location_id = $id
		cell_id = Get-CellId $x $y
		location_type = [string]$item[3]
		display_name = [string]$item[4]
		is_primary = $false
		content_tags = @($item[5])
	})
	$routes.Add([ordered]@{
		route_id = "route_$($id)_to_anchor"
		from_location_id = Get-AnchorId $x $y
		to_location_id = $id
		distance_units = 100
		bidirectional = $true
	})
}

function Add-Character {
	param(
		[string]$Id, [string]$Name, [int]$BirthYearOffset, [int]$BirthMonth, [int]$BirthDay,
		[string]$PathId, [string]$RealmId, [int]$X, [int]$Y, [string]$LocationId,
		[AllowNull()][string]$OrganizationId, [bool]$IsFocus
	)
	$characters.Add([ordered]@{
		character_id = $Id; display_name = $Name
		birth_year_offset = $BirthYearOffset; birth_lunar_month = $BirthMonth
		birth_is_leap_month = $false; birth_lunar_day = $BirthDay
		path_id = $PathId; realm_id = $RealmId; life_state = 'alive'
		cell_id = Get-CellId $X $Y; location_id = $LocationId
		organization_id = if ([string]::IsNullOrEmpty($OrganizationId)) { $null } else { $OrganizationId }
		is_focus_character = $IsFocus
		decision_profile = Get-DecisionProfile $Id $BirthYearOffset $PathId $OrganizationId
	})
}

# 太衡宗：2紫府、3筑基、5练气、2胎息；太虚7、玄岳5。
Add-Character 'character_shen_hengyue' '沈衡岳' -186 1 8 'path_taixu_sword' 'realm_zifu' 2 1 'location_taiheng_gate' 'organization_taiheng' $true
Add-Character 'character_gu_changfeng' '顾长风' -163 7 12 'path_taixu_sword' 'realm_zifu' 2 1 'location_taiheng_gate' 'organization_taiheng' $false
Add-Character 'character_pei_zhaochuan' '裴照川' -104 3 18 'path_xuanyue_body' 'realm_foundation' 2 1 'location_taiheng_gate' 'organization_taiheng' $true
Add-Character 'character_luo_jingchen' '罗景辰' -48 9 6 'path_taixu_sword' 'realm_qi_refining' 2 1 'location_taiheng_gate' 'organization_taiheng' $false
Add-Character 'character_han_song' '韩嵩' -91 5 20 'path_taixu_sword' 'realm_foundation' 2 0 (Get-AnchorId 2 0) 'organization_taiheng' $false
Add-Character 'character_zhao_yanshi' '赵岩石' -87 11 3 'path_xuanyue_body' 'realm_foundation' 2 0 (Get-AnchorId 2 0) 'organization_taiheng' $false
Add-Character 'character_lin_qingya' '林清崖' -43 2 15 'path_taixu_sword' 'realm_qi_refining' 1 1 (Get-AnchorId 1 1) 'organization_taiheng' $false
Add-Character 'character_qin_muyan' '秦暮岩' -39 8 22 'path_taixu_sword' 'realm_qi_refining' 1 1 (Get-AnchorId 1 1) 'organization_taiheng' $false
Add-Character 'character_xie_gang' '谢罡' -52 4 9 'path_xuanyue_body' 'realm_qi_refining' 3 1 (Get-AnchorId 3 1) 'organization_taiheng' $false
Add-Character 'character_duan_feihe' '段飞鹤' -35 10 17 'path_xuanyue_body' 'realm_qi_refining' 3 1 (Get-AnchorId 3 1) 'organization_taiheng' $false
Add-Character 'character_ye_zhiming' '叶知明' -22 6 11 'path_taixu_sword' 'realm_fetal_breath' 2 2 (Get-AnchorId 2 2) 'organization_taiheng' $false
Add-Character 'character_tang_an' '唐安' -18 12 5 'path_xuanyue_body' 'realm_fetal_breath' 2 2 (Get-AnchorId 2 2) 'organization_taiheng' $false

# 青岚谷：1紫府、1筑基、3练气、2胎息。
Add-Character 'character_liu_hanzhang' '柳含章' -171 2 9 'path_qingmu_vitality' 'realm_zifu' 1 5 'location_qinglan_valley' 'organization_qinglan' $true
Add-Character 'character_su_wanqing' '苏晚青' -96 8 14 'path_qingmu_vitality' 'realm_foundation' 1 5 'location_qinglan_valley' 'organization_qinglan' $true
Add-Character 'character_mu_lingzhi' '穆灵芝' -46 4 21 'path_qingmu_vitality' 'realm_qi_refining' 1 5 'location_qinglan_valley' 'organization_qinglan' $false
Add-Character 'character_wen_sucheng' '温素成' -41 10 7 'path_qingmu_vitality' 'realm_qi_refining' 0 5 (Get-AnchorId 0 5) 'organization_qinglan' $false
Add-Character 'character_ning_caowei' '宁草微' -33 1 25 'path_qingmu_vitality' 'realm_qi_refining' 0 5 (Get-AnchorId 0 5) 'organization_qinglan' $false
Add-Character 'character_bai_xiaoman' '白小满' -20 7 16 'path_qingmu_vitality' 'realm_fetal_breath' 1 6 (Get-AnchorId 1 6) 'organization_qinglan' $false
Add-Character 'character_he_yuan' '何远' -17 11 8 'path_qingmu_vitality' 'realm_fetal_breath' 1 6 (Get-AnchorId 1 6) 'organization_qinglan' $false

# 赤霄门：2筑基、3练气、2胎息。
Add-Character 'character_huo_xuanlie' '霍玄烈' -109 6 4 'path_chixiao_fire' 'realm_foundation' 6 4 'location_chixiao_fort' 'organization_chixiao' $true
Add-Character 'character_fang_chilie' '方赤烈' -82 12 19 'path_chixiao_fire' 'realm_foundation' 6 4 'location_chixiao_fort' 'organization_chixiao' $false
Add-Character 'character_zhu_mingsha' '祝明砂' -37 3 13 'path_chixiao_fire' 'realm_qi_refining' 6 4 'location_chixiao_fort' 'organization_chixiao' $true
Add-Character 'character_lu_yan' '陆焰' -44 9 23 'path_chixiao_fire' 'realm_qi_refining' 6 3 (Get-AnchorId 6 3) 'organization_chixiao' $false
Add-Character 'character_shi_zheng' '石铮' -31 5 10 'path_chixiao_fire' 'realm_qi_refining' 6 3 (Get-AnchorId 6 3) 'organization_chixiao' $false
Add-Character 'character_gao_huo' '高火' -19 1 17 'path_chixiao_fire' 'realm_fetal_breath' 7 4 (Get-AnchorId 7 4) 'organization_chixiao' $false
Add-Character 'character_meng_lian' '孟炼' -16 8 3 'path_chixiao_fire' 'realm_fetal_breath' 7 4 (Get-AnchorId 7 4) 'organization_chixiao' $false

# 流云观：2练气、2胎息。
Add-Character 'character_yun_zhiwei' '云知微' -54 4 12 'path_liuyun_talisman' 'realm_qi_refining' 4 6 'location_liuyun_temple' 'organization_liuyun' $true
Add-Character 'character_ji_qinghe' '纪轻鹤' -29 10 20 'path_liuyun_talisman' 'realm_qi_refining' 4 6 'location_liuyun_temple' 'organization_liuyun' $false
Add-Character 'character_tao_xiaofu' '陶小符' -18 2 7 'path_liuyun_talisman' 'realm_fetal_breath' 4 6 'location_liuyun_temple' 'organization_liuyun' $false
Add-Character 'character_lin_azhi' '林阿枝' -15 6 24 'path_liuyun_talisman' 'realm_fetal_breath' 4 6 'location_liuyun_temple' 'organization_liuyun' $false

# 散修：1筑基、3练气、6胎息。
Add-Character 'character_jiang_hanting' '江寒汀' -113 11 9 'path_hanyuan_water' 'realm_foundation' 2 7 'location_hanyuan_pool' $null $true
Add-Character 'character_xia_zhou' '夏舟' -47 5 18 'path_hanyuan_water' 'realm_qi_refining' 3 3 'location_four_way_post' $null $false
Add-Character 'character_mo_qing' '莫青' -36 9 2 'path_qingmu_vitality' 'realm_qi_refining' 4 4 'location_sunken_wood_ruin' $null $false
Add-Character 'character_yan_wuji' '燕无羁' -42 1 14 'path_taixu_sword' 'realm_qi_refining' 4 2 'location_cloudbreak_pass' $null $false
Add-Character 'character_han_xiaoyu' '韩小雨' -21 7 5 'path_hanyuan_water' 'realm_fetal_breath' 3 6 'location_south_marsh_market' $null $false
Add-Character 'character_yu_shuang' '俞霜' -19 12 11 'path_hanyuan_water' 'realm_fetal_breath' 5 4 'location_mirror_river_ferry' $null $false
Add-Character 'character_chen_lu' '陈露' -17 3 26 'path_hanyuan_water' 'realm_fetal_breath' 6 0 (Get-AnchorId 6 0) $null $false
Add-Character 'character_pang_shan' '庞山' -24 8 8 'path_xuanyue_body' 'realm_fetal_breath' 0 2 'location_xuansha_mine' $null $false
Add-Character 'character_luo_hong' '罗红' -20 4 16 'path_chixiao_fire' 'realm_fetal_breath' 3 3 'location_four_way_post' $null $false
Add-Character 'character_wen_yun' '闻云' -16 10 6 'path_liuyun_talisman' 'realm_fetal_breath' 3 6 'location_south_marsh_market' $null $false

$organizationDefinitions = @(
	@('organization_taiheng','太衡宗','character_shen_hengyue','location_taiheng_gate',@('cell_x2_y0','cell_x1_y1','cell_x2_y1','cell_x3_y1','cell_x2_y2')),
	@('organization_qinglan','青岚谷','character_liu_hanzhang','location_qinglan_valley',@('cell_x0_y5','cell_x1_y5','cell_x1_y6')),
	@('organization_chixiao','赤霄门','character_huo_xuanlie','location_chixiao_fort',@('cell_x6_y3','cell_x6_y4','cell_x7_y4')),
	@('organization_liuyun','流云观','character_yun_zhiwei','location_liuyun_temple',@('cell_x4_y6'))
)
$organizations = [System.Collections.Generic.List[object]]::new()
foreach ($definition in $organizationDefinitions) {
	$organizationId = [string]$definition[0]
	$memberIds = @($characters | Where-Object { $_.organization_id -eq $organizationId } | ForEach-Object { $_.character_id })
	$organizations.Add([ordered]@{
		organization_id = $organizationId
		display_name = [string]$definition[1]
		manager_character_id = [string]$definition[2]
		base_location_id = [string]$definition[3]
		territory_cell_ids = @($definition[4])
		member_character_ids = $memberIds
		resource_placeholder = 0
	})
}

$document = [ordered]@{
	scenario_schema_version = 2
	scenario_id = 'scenario_m1_default'
	display_name = '首张可见模拟地图'
	map = [ordered]@{ width = 8; height = 8 }
	cells = @($cells)
	locations = @($locations)
	routes = @($routes)
	organizations = @($organizations)
	characters = @($characters)
}

$outputDirectory = Split-Path -Parent $OutputPath
if (-not (Test-Path -LiteralPath $outputDirectory -PathType Container)) {
	New-Item -ItemType Directory -Path $outputDirectory | Out-Null
}
$json = $document | ConvertTo-Json -Depth 12
$json = $json.Replace("`r`n", "`n") + "`n"
[IO.File]::WriteAllText($OutputPath, $json, $utf8NoBom)

Write-Output "CELLS=$($cells.Count)"
Write-Output "LOCATIONS=$($locations.Count)"
Write-Output "ROUTES=$($routes.Count)"
Write-Output "ORGANIZATIONS=$($organizations.Count)"
Write-Output "CHARACTERS=$($characters.Count)"
Write-Output "OUTPUT=$OutputPath"

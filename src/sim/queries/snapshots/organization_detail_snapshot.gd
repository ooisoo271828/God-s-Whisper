class_name OrganizationDetailSnapshot
extends RefCounted

var summary: RefCounted
var members: Array[Dictionary] = []
var territory_cells: Array[Dictionary] = []
var resources: Dictionary = {}
var positions: Array[Dictionary] = []
var reports: Array[Dictionary] = []
var readable_report_count: int = 0
var issues: Array[Dictionary] = []
var affair_domain_reviews: Array[Dictionary] = []
var decisions: Array[Dictionary] = []
var reservations: Array[Dictionary] = []
var decision_rejection_reasons: Array[String] = []
var tasks: Array[Dictionary] = []
var active_tasks: Array[Dictionary] = []
var historical_tasks: Array[Dictionary] = []
var task_participant_slots: Array[Dictionary] = []
var task_rejection_reasons: Array[String] = []
var merit_value_by_character: Dictionary = {}
var contribution_points_by_character: Dictionary = {}
var task_account_entries: Array[Dictionary] = []
var last_recruitment_review: Dictionary = {}

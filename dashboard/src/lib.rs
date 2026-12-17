use std::collections::{HashMap, HashSet};
use std::hash::Hash;

use serde::{Deserialize, Serialize};
use wasm_bindgen::prelude::*;

#[derive(Clone, Deserialize, Serialize)]
pub struct Report {
    pub schema_version: u32,
    #[serde(default)]
    pub records: Vec<Record>,
    #[serde(default)]
    pub historical_repairs: Vec<Case>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Record {
    pub run: Run,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub discovery: Option<Discovery>,
    #[serde(default)]
    pub metrics: Option<Metrics>,
    #[serde(default)]
    pub cases: Vec<Case>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Run {
    pub id: u64,
    pub attempt: u32,
    #[serde(default)]
    pub fix_attempt: Option<u32>,
    #[serde(default)]
    pub cohort: Option<String>,
    #[serde(default)]
    pub branch: Option<String>,
    #[serde(default)]
    pub url: Option<String>,
    #[serde(default)]
    pub started_at: Option<String>,
    #[serde(default)]
    pub finished_at: Option<String>,
    #[serde(default)]
    pub duration_seconds: Option<u64>,
    #[serde(default)]
    pub conclusion: Option<String>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Metrics {
    #[serde(default)]
    pub discovered: Option<u64>,
    #[serde(default)]
    pub selection_known: Option<bool>,
    #[serde(default)]
    pub selected: Option<u64>,
    #[serde(default)]
    pub attempted: Option<u64>,
    #[serde(default)]
    pub proposed: Option<u64>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Case {
    #[serde(default)]
    pub repository: Option<String>,
    #[serde(default)]
    pub workflow: Option<String>,
    #[serde(default)]
    pub run_url: Option<String>,
    #[serde(default)]
    pub workflow_id: Option<u64>,
    #[serde(default)]
    pub status: Option<String>,
    #[serde(default)]
    pub pr_url: Option<String>,
    #[serde(default)]
    pub proposed_head_sha: Option<String>,
    #[serde(default)]
    pub proposal_checks: Option<ProposalChecks>,
    #[serde(default)]
    pub task_compliance: Option<Evaluation>,
    #[serde(default)]
    pub diagnosis_accuracy: Option<Evaluation>,
    #[serde(default)]
    pub repair_correctness: Option<Evaluation>,
    #[serde(default)]
    pub pull_request_outcome: Option<PullRequestOutcome>,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub maintainer_time: Option<MaintainerTime>,
    #[serde(default)]
    pub fixes: Vec<Fix>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Fix {
    pub id: String,
    pub category: FixCategory,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Discovery {
    pub attempt: u32,
    pub repositories: Vec<RepositoryScan>,
    #[serde(default)]
    pub audited_failures: Vec<DiscoveryAudit>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct RepositoryScan {
    pub repository: String,
    pub scanned: bool,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct DiscoveryAudit {
    pub repository: String,
    pub expected: u64,
    pub found: u64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub expected_failed_run_urls: Option<Vec<String>>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct ProposalChecks {
    pub style: String,
    pub quality: String,
    pub security: String,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct MaintainerTime {
    pub fix_count: u32,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fix_counts: Option<HashMap<FixCategory, u32>>,
    pub categories: Vec<FixCategory>,
    pub hands_on_minutes: f64,
}

#[derive(Clone, Copy, Deserialize, Eq, Hash, PartialEq, Serialize)]
#[serde(rename_all = "snake_case")]
pub enum FixCategory {
    Lint,
    Formatting,
    Sca,
    Sast,
    Dast,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Evaluation {
    #[serde(default)]
    pub status: Option<String>,
    #[serde(default)]
    pub evidence: Vec<String>,
    #[serde(default)]
    pub rubric_version: Option<String>,
    #[serde(default)]
    pub judgment: Option<Judgment>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Judgment {
    pub status: String,
    pub rubric_version: Option<String>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct PullRequestOutcome {
    #[serde(default)]
    pub state: Option<String>,
    #[serde(default)]
    pub merged_at: Option<String>,
    pub first_passed_at: Option<String>,
    #[serde(default)]
    pub post_merge_status: Option<String>,
    #[serde(default)]
    pub post_merge_evidence_url: Option<String>,
}

#[derive(Serialize)]
struct Filters {
    repositories: Vec<String>,
    cohorts: Vec<String>,
}

#[derive(Serialize)]
struct DiagnosisSummary {
    evaluated: Option<u64>,
    passed: Option<u64>,
}

#[derive(Serialize)]
struct Summary {
    runs: u64,
    discovered: Option<u64>,
    attempted: Option<u64>,
    proposed: Option<u64>,
    diagnosis_accuracy: DiagnosisSummary,
}

#[derive(Serialize)]
struct View {
    summary: Summary,
    time_savings: Vec<TimeSavings>,
    monthly_minutes: HashMap<String, HashMap<FixCategory, f64>>,
    discovery: DiscoverySummary,
    capabilities: Capabilities,
    records: Vec<Record>,
}

#[derive(Default, Serialize)]
struct DiscoverySummary {
    eligible_scans: u64,
    completed_scans: u64,
    audited_scans: u64,
    expected_failures: u64,
    found_failures: u64,
    assessed_reports: u64,
    resolved_failures: u64,
    ambiguous_audits: u64,
}

impl Case {
    fn is_resolved(&self) -> bool {
        self.status.as_deref() == Some("pr_proposed")
            && self.pr_url.is_some()
            && self
                .diagnosis_accuracy
                .as_ref()
                .and_then(|evaluation| evaluation.status.as_deref())
                == Some("pass")
            && self
                .repair_correctness
                .as_ref()
                .and_then(|evaluation| evaluation.judgment.as_ref())
                .is_some_and(|judgment| judgment.status == "pass")
            && self.proposal_checks.as_ref().is_some_and(|checks| {
                [&checks.style, &checks.quality, &checks.security]
                    .iter()
                    .all(|status| matches!(status.as_str(), "pass" | "not_applicable"))
            })
    }
}

impl DiscoverySummary {
    fn observe_audit(&mut self, audit: &DiscoveryAudit, cases: &[Case]) {
        let mut reported = HashSet::new();
        let mut resolved = HashSet::new();
        for case in cases {
            if case.repository.as_deref() != Some(&audit.repository) {
                continue;
            }
            if let Some(url) = case.run_url.as_deref() {
                reported.insert(url);
                if case.is_resolved() {
                    resolved.insert(url);
                }
            }
        }
        self.audited_scans += 1;
        self.expected_failures += audit.expected;
        self.found_failures += audit.found;
        self.assessed_reports += reported.len() as u64;

        // Aggregate audits establish the overlap only when all reports are correct,
        // all have the same repair outcome, or no failures were found.
        if let Some(expected) = &audit.expected_failed_run_urls {
            self.resolved_failures += expected
                .iter()
                .filter(|url| resolved.contains(url.as_str()))
                .count() as u64;
        } else if reported.len() as u64 == audit.found {
            self.resolved_failures += resolved.len() as u64;
        } else if resolved.len() == reported.len() {
            self.resolved_failures += audit.found;
        } else if audit.found > 0 && !resolved.is_empty() {
            self.ambiguous_audits += 1;
        }
    }

    fn from_records(records: &[Record], repository: &str) -> Self {
        let mut summary = Self::default();
        let mut seen = HashSet::new();
        for record in records {
            let Some(discovery) = &record.discovery else {
                continue;
            };
            if !seen.insert((record.run.id, discovery.attempt)) {
                continue;
            }
            for scan in &discovery.repositories {
                if repository.is_empty() || scan.repository == repository {
                    summary.eligible_scans += 1;
                    summary.completed_scans += u64::from(scan.scanned);
                }
            }
            for audit in &discovery.audited_failures {
                if repository.is_empty() || audit.repository == repository {
                    summary.observe_audit(audit, &record.cases);
                }
            }
        }
        summary
    }
}

#[derive(Default, Serialize)]
struct VerdictCounts {
    passed: u64,
    failed: u64,
    pending: u64,
    missing: u64,
    unavailable: u64,
    unassessed: u64,
    not_applicable: u64,
}

impl VerdictCounts {
    fn observe(&mut self, verdict: Option<&str>) {
        match verdict {
            Some("pass") => self.passed += 1,
            Some("fail") => self.failed += 1,
            Some("pending") => self.pending += 1,
            Some("missing") => self.missing += 1,
            Some("unavailable" | "unverified") => self.unavailable += 1,
            Some("not_applicable") => self.not_applicable += 1,
            _ => self.unassessed += 1,
        }
    }
}

#[derive(Default, Serialize)]
struct Capabilities {
    diagnosis: VerdictCounts,
    style: VerdictCounts,
    quality: VerdictCounts,
    security: VerdictCounts,
    repair: VerdictCounts,
    post_merge: VerdictCounts,
}

impl Capabilities {
    fn from_records(records: &[Record], historical: &[&Case]) -> Self {
        let mut capabilities = Self::default();
        let mut diagnoses = HashMap::new();
        let mut repairs = HashMap::new();
        let mut checks = HashSet::new();
        let mut merged_workflows = HashSet::new();

        for record in records {
            let run = &record.run;
            for case in &record.cases {
                let Some(run_url) = case.run_url.as_deref() else {
                    continue;
                };
                if matches!(
                    case.status.as_deref(),
                    Some("failed" | "no_change" | "pr_proposed")
                ) {
                    record_judgment(
                        &mut diagnoses,
                        (run.id, run.fix_attempt.unwrap_or(run.attempt), run_url),
                        case.diagnosis_accuracy
                            .as_ref()
                            .and_then(|evaluation| evaluation.status.as_deref()),
                    );
                }
                let (Some("pr_proposed"), Some(pr_url)) =
                    (case.status.as_deref(), case.pr_url.as_deref())
                else {
                    continue;
                };
                let head = case.proposed_head_sha.as_deref();
                record_judgment(
                    &mut repairs,
                    (pr_url, head, run_url),
                    case.repair_correctness
                        .as_ref()
                        .and_then(|evaluation| evaluation.judgment.as_ref())
                        .map(|judgment| judgment.status.as_str()),
                );
                if checks.insert(pr_url) {
                    let proposal_checks = case.proposal_checks.as_ref();
                    capabilities
                        .style
                        .observe(proposal_checks.map(|checks| checks.style.as_str()));
                    capabilities
                        .quality
                        .observe(proposal_checks.map(|checks| checks.quality.as_str()));
                    capabilities
                        .security
                        .observe(proposal_checks.map(|checks| checks.security.as_str()));
                }
            }
        }
        for case in records
            .iter()
            .flat_map(|record| &record.cases)
            .chain(historical.iter().copied())
        {
            if let (Some("pr_proposed"), Some(pr_url), Some(outcome)) = (
                case.status.as_deref(),
                case.pr_url.as_deref(),
                &case.pull_request_outcome,
            ) && outcome.merged_at.is_some()
                && merged_workflows.insert((pr_url, case.workflow_id))
            {
                capabilities
                    .post_merge
                    .observe(outcome.post_merge_status.as_deref());
            }
        }
        for verdict in diagnoses.into_values() {
            capabilities.diagnosis.observe(verdict);
        }
        for verdict in repairs.into_values() {
            capabilities.repair.observe(verdict);
        }
        capabilities
    }
}

fn record_judgment<'a, K: Eq + Hash>(
    judgments: &mut HashMap<K, Option<&'a str>>,
    key: K,
    status: Option<&'a str>,
) {
    let verdict = judgments.entry(key).or_default();
    if verdict.is_none() && matches!(status, Some("pass" | "fail")) {
        *verdict = status;
    }
}

#[derive(Serialize)]
struct TimeSavings {
    category: Option<FixCategory>,
    benchmark_minutes: Option<u32>,
    cases: usize,
    excluded: usize,
    saved_percent: Option<f64>,
}

impl FixCategory {
    fn minutes(self) -> u32 {
        match self {
            Self::Lint | Self::Formatting => 5,
            Self::Sca | Self::Sast | Self::Dast => 30,
        }
    }
}

fn monthly_minutes<'a>(
    cases: impl Iterator<Item = &'a Case>,
) -> HashMap<String, HashMap<FixCategory, f64>> {
    // A fix can resolve multiple workflows. Keep its earliest verified success.
    let mut proposals = HashMap::new();
    for case in cases {
        let (Some("pr_proposed"), Some(url), Some(outcome)) = (
            case.status.as_deref(),
            case.pr_url.as_deref(),
            &case.pull_request_outcome,
        ) else {
            continue;
        };
        let (Some(merged), Some(passed)) = (
            outcome.merged_at.as_deref(),
            outcome.first_passed_at.as_deref(),
        ) else {
            continue;
        };
        let Some(month) = merged.max(passed).get(..7) else {
            continue;
        };
        if case.fixes.is_empty() {
            continue;
        }
        let fixes = proposals.entry(url).or_insert_with(HashMap::new);
        for fix in &case.fixes {
            let credit = fixes.entry(&fix.id).or_insert((month, fix.category));
            if month < credit.0 {
                *credit = (month, fix.category);
            }
        }
    }

    // Seconds divide exactly for every possible number of categories (1–5).
    let mut totals: HashMap<String, HashMap<FixCategory, u64>> = HashMap::new();
    for fixes in proposals.into_values() {
        let mut first_months = HashMap::new();
        for (month, category) in fixes.into_values() {
            let seconds = totals.entry(month.to_owned()).or_default();
            *seconds.entry(category).or_default() += u64::from(category.minutes()) * 60;
            let first = first_months.entry(category).or_insert(month);
            *first = month.min(*first);
        }
        // Allocate one share per category in its first credited month.
        let share = 1200 / first_months.len() as u64;
        for (category, month) in first_months {
            let seconds = totals.entry(month.to_owned()).or_default();
            *seconds.entry(category).or_default() += share;
        }
    }
    totals
        .into_iter()
        .map(|(month, seconds)| {
            let minutes = seconds
                .into_iter()
                .map(|(category, value)| (category, value as f64 / 60.0))
                .collect();
            (month, minutes)
        })
        .collect()
}

impl MaintainerTime {
    fn saved_percent(&self) -> Option<f64> {
        let categories: HashSet<_> = self.categories.iter().copied().collect();
        let first = categories.iter().next()?;
        if self.hands_on_minutes < 0.0 || categories.len() > self.fix_count as usize {
            return None;
        }
        let minutes = if let Some(counts) = &self.fix_counts {
            if counts.len() != categories.len()
                || counts.values().map(|&n| u64::from(n)).sum::<u64>() != u64::from(self.fix_count)
                || categories
                    .iter()
                    .any(|category| counts.get(category).copied().unwrap_or(0) == 0)
            {
                return None;
            }
            counts
                .iter()
                .map(|(category, &n)| f64::from(category.minutes()) * f64::from(n))
                .sum()
        } else if categories
            .iter()
            .all(|category| category.minutes() == first.minutes())
        {
            f64::from(first.minutes()) * f64::from(self.fix_count)
        } else if categories.len() == self.fix_count as usize {
            categories
                .iter()
                .map(|category| f64::from(category.minutes()))
                .sum()
        } else {
            return None;
        };
        let manual = 20.0 + minutes;
        Some((manual - self.hands_on_minutes) / manual * 100.0)
    }
}

impl TimeSavings {
    fn from_records(records: &[Record]) -> Vec<Self> {
        let mut measured = HashSet::new();
        let mut groups: HashMap<_, Vec<f64>> = HashMap::new();
        let mut excluded = HashMap::new();
        for case in records.iter().flat_map(|record| &record.cases) {
            let (Some(pr_url), Some(maintainer_time)) = (&case.pr_url, &case.maintainer_time)
            else {
                continue;
            };
            if !measured.insert(pr_url) {
                continue;
            }
            let category = match maintainer_time.categories.as_slice() {
                [category] => Some(*category),
                _ => None,
            };
            if let Some(percent) = maintainer_time.saved_percent() {
                groups.entry(category).or_default().push(percent);
            } else {
                *excluded.entry(category).or_default() += 1;
            }
        }
        [
            Some(FixCategory::Lint),
            Some(FixCategory::Formatting),
            Some(FixCategory::Sca),
            Some(FixCategory::Sast),
            Some(FixCategory::Dast),
            None,
        ]
        .into_iter()
        .map(|category| {
            let mut percentages = groups.remove(&category).unwrap_or_default();
            percentages.sort_by(f64::total_cmp);
            let cases = percentages.len();
            let saved_percent = match cases {
                0 => None,
                n if n % 2 == 0 => Some(percentages[n / 2 - 1].midpoint(percentages[n / 2])),
                n => Some(percentages[n / 2]),
            };
            Self {
                category,
                benchmark_minutes: category.map(FixCategory::minutes),
                cases,
                excluded: excluded.remove(&category).unwrap_or_default(),
                saved_percent,
            }
        })
        .collect()
    }
}

#[wasm_bindgen]
pub struct Dashboard {
    report: Report,
}

#[wasm_bindgen]
impl Dashboard {
    #[wasm_bindgen(constructor)]
    pub fn new(report_json: &str) -> Result<Dashboard, JsError> {
        let report: Report = serde_json::from_str(report_json)
            .map_err(|error| JsError::new(&format!("Expected Night Shift report JSON: {error}")))?;
        if report.schema_version != 1 {
            return Err(JsError::new("Expected Night Shift report schema version 1"));
        }
        Ok(Self { report })
    }

    pub fn filters_json(&self) -> Result<String, JsError> {
        let mut repositories: Vec<String> = self
            .report
            .records
            .iter()
            .flat_map(|record| {
                record
                    .cases
                    .iter()
                    .filter_map(|case| case.repository.clone())
                    .chain(
                        record
                            .discovery
                            .iter()
                            .flat_map(|discovery| &discovery.repositories)
                            .map(|scan| scan.repository.clone()),
                    )
            })
            .chain(
                self.report
                    .historical_repairs
                    .iter()
                    .filter_map(|case| case.repository.clone()),
            )
            .collect();
        repositories.sort();
        repositories.dedup();
        let mut cohorts: Vec<String> = self
            .report
            .records
            .iter()
            .filter_map(|record| record.run.cohort.clone())
            .collect();
        if !self.report.historical_repairs.is_empty() {
            cohorts.push("intervention".to_owned());
        }
        cohorts.sort();
        cohorts.dedup();
        serde_json::to_string(&Filters {
            repositories,
            cohorts,
        })
        .map_err(|error| JsError::new(&format!("Could not encode dashboard filters: {error}")))
    }

    pub fn view_json(
        &self,
        cohort: &str,
        repository: &str,
        show_unselected: bool,
    ) -> Result<String, JsError> {
        let mut records: Vec<Record> = self
            .report
            .records
            .iter()
            .filter(|record| cohort.is_empty() || record.run.cohort.as_deref() == Some(cohort))
            .cloned()
            .collect();
        records.sort_by(|left, right| {
            (&right.run.started_at, right.run.id, right.run.attempt).cmp(&(
                &left.run.started_at,
                left.run.id,
                left.run.attempt,
            ))
        });
        let discovery = DiscoverySummary::from_records(&records, repository);
        if !repository.is_empty() {
            for record in &mut records {
                record
                    .cases
                    .retain(|case| case.repository.as_deref() == Some(repository));
                record.metrics = Some(Metrics::for_cases(&record.cases, record.metrics.as_ref()));
            }
            records.retain(|record| !record.cases.is_empty());
        }

        let summary: Summary = Summary::from_records(&records);
        let time_savings = TimeSavings::from_records(&records);
        let historical: Vec<&Case> = self
            .report
            .historical_repairs
            .iter()
            .filter(|case| {
                (cohort.is_empty() || cohort == "intervention")
                    && (repository.is_empty() || case.repository.as_deref() == Some(repository))
            })
            .collect();
        let capabilities = Capabilities::from_records(&records, &historical);
        if !show_unselected {
            for record in &mut records {
                record
                    .cases
                    .retain(|case| case.status.as_deref() != Some("unselected"));
            }
        }

        let view: View = View {
            summary,
            time_savings,
            monthly_minutes: monthly_minutes(
                records
                    .iter()
                    .flat_map(|record| &record.cases)
                    .chain(historical),
            ),
            discovery,
            capabilities,
            records,
        };
        serde_json::to_string(&view)
            .map_err(|error| JsError::new(&format!("Could not encode dashboard view: {error}")))
    }
}

impl Metrics {
    fn for_cases(cases: &[Case], source: Option<&Self>) -> Self {
        let selection_known = source.and_then(|metrics| metrics.selection_known);
        let has_counts = source.is_some() && selection_known != Some(false);
        Self {
            discovered: Some(cases.len() as u64),
            selection_known,
            selected: has_counts.then(|| {
                cases
                    .iter()
                    .filter(|case| case.status.as_deref() != Some("unselected"))
                    .count() as u64
            }),
            attempted: has_counts.then(|| {
                cases
                    .iter()
                    .filter(|case| {
                        matches!(
                            case.status.as_deref(),
                            Some("failed" | "no_change" | "pr_proposed")
                        )
                    })
                    .count() as u64
            }),
            proposed: has_counts.then(|| {
                cases
                    .iter()
                    .filter(|case| case.status.as_deref() == Some("pr_proposed"))
                    .count() as u64
            }),
        }
    }
}

impl Summary {
    fn from_records(records: &[Record]) -> Self {
        let mut executions = HashSet::new();
        let mut summary: Self = Self {
            runs: 0,
            discovered: None,
            attempted: None,
            proposed: None,
            diagnosis_accuracy: DiagnosisSummary {
                evaluated: Some(0),
                passed: Some(0),
            },
        };
        for record in records {
            let run: &Run = &record.run;
            if !executions.insert((
                run.id,
                run.fix_attempt.unwrap_or(run.attempt),
                run.cohort.as_deref(),
            )) {
                continue;
            }
            summary.runs += 1;
            if let Some(metrics) = &record.metrics {
                add_observed(&mut summary.discovered, metrics.discovered);
                add_observed(&mut summary.attempted, metrics.attempted);
                add_observed(&mut summary.proposed, metrics.proposed);
            }
            for evaluation in record
                .cases
                .iter()
                .filter_map(|case| case.diagnosis_accuracy.as_ref())
            {
                match evaluation.status.as_deref() {
                    Some("pass") => {
                        add_observed(&mut summary.diagnosis_accuracy.evaluated, Some(1));
                        add_observed(&mut summary.diagnosis_accuracy.passed, Some(1));
                    }
                    Some("fail") => {
                        add_observed(&mut summary.diagnosis_accuracy.evaluated, Some(1))
                    }
                    _ => {}
                }
            }
        }
        summary
    }
}

fn add_observed(total: &mut Option<u64>, observed: Option<u64>) {
    if let Some(observed) = observed {
        *total = Some(total.unwrap_or(0) + observed);
    }
}

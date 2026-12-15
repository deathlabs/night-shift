use std::collections::HashSet;

use serde::{Deserialize, Serialize};
use wasm_bindgen::prelude::*;

#[derive(Clone, Deserialize, Serialize)]
pub struct Report {
    pub schema_version: u32,
    #[serde(default)]
    pub records: Vec<Record>,
}

#[derive(Clone, Deserialize, Serialize)]
pub struct Record {
    pub run: Run,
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
    pub status: Option<String>,
    #[serde(default)]
    pub pr_url: Option<String>,
    #[serde(default)]
    pub task_compliance: Option<Evaluation>,
    #[serde(default)]
    pub diagnosis_accuracy: Option<Evaluation>,
    #[serde(default)]
    pub repair_correctness: Option<Evaluation>,
    #[serde(default)]
    pub pull_request_outcome: Option<PullRequestOutcome>,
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
    records: Vec<Record>,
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
            .flat_map(|record| record.cases.iter())
            .filter_map(|case| case.repository.clone())
            .collect();
        repositories.sort();
        repositories.dedup();
        let mut cohorts: Vec<String> = self
            .report
            .records
            .iter()
            .filter_map(|record| record.run.cohort.clone())
            .collect();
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
        if !repository.is_empty() {
            for record in &mut records {
                record
                    .cases
                    .retain(|case| case.repository.as_deref() == Some(repository));
                record.metrics = Some(Metrics::for_cases(&record.cases, record.metrics.as_ref()));
            }
            records.retain(|record| !record.cases.is_empty());
        }
        records.sort_by(|left, right| {
            (&right.run.started_at, right.run.id, right.run.attempt).cmp(&(
                &left.run.started_at,
                left.run.id,
                left.run.attempt,
            ))
        });

        let summary: Summary = Summary::from_records(&records);
        if !show_unselected {
            for record in &mut records {
                record
                    .cases
                    .retain(|case| case.status.as_deref() != Some("unselected"));
            }
        }

        let view: View = View { summary, records };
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

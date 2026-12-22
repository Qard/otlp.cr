use std::collections::BTreeMap;
use std::env;
use std::fs;
use std::path::Path;

use anyhow::{bail, Context, Result};
use base64::Engine as _;
use opentelemetry_proto::tonic::collector::logs::v1::{
    ExportLogsPartialSuccess, ExportLogsServiceRequest, ExportLogsServiceResponse,
};
use opentelemetry_proto::tonic::collector::metrics::v1::{
    ExportMetricsPartialSuccess, ExportMetricsServiceRequest, ExportMetricsServiceResponse,
};
use opentelemetry_proto::tonic::collector::profiles::v1development::{
    ExportProfilesPartialSuccess, ExportProfilesServiceRequest, ExportProfilesServiceResponse,
};
use opentelemetry_proto::tonic::collector::trace::v1::{
    ExportTracePartialSuccess, ExportTraceServiceRequest, ExportTraceServiceResponse,
};
use opentelemetry_proto::tonic::common::v1::any_value::Value as AnyVal;
use opentelemetry_proto::tonic::common::v1::{
    AnyValue, ArrayValue, EntityRef, InstrumentationScope, KeyValue, KeyValueList,
};
use opentelemetry_proto::tonic::logs::v1::{LogRecord, ResourceLogs, ScopeLogs};
use opentelemetry_proto::tonic::metrics::v1::exemplar::Value as ExemplarVal;
use opentelemetry_proto::tonic::metrics::v1::exponential_histogram_data_point::Buckets;
use opentelemetry_proto::tonic::metrics::v1::metric::Data as MetricData;
use opentelemetry_proto::tonic::metrics::v1::number_data_point::Value as NumberVal;
use opentelemetry_proto::tonic::metrics::v1::summary_data_point::ValueAtQuantile;
use opentelemetry_proto::tonic::metrics::v1::{
    AggregationTemporality, Exemplar, ExponentialHistogram, ExponentialHistogramDataPoint, Gauge,
    Histogram, HistogramDataPoint, Metric, NumberDataPoint, ResourceMetrics, ScopeMetrics, Sum,
    Summary, SummaryDataPoint,
};
use opentelemetry_proto::tonic::profiles::v1development::{
    AggregationTemporality as ProfileTemporality, Function as ProfileFunction, KeyValueAndUnit,
    Line as ProfileLine, Link as ProfileLink, Location as ProfileLocation,
    Mapping as ProfileMapping, Profile, ProfilesDictionary, ResourceProfiles,
    Sample as ProfileSample, ScopeProfiles, Stack as ProfileStack, ValueType as ProfileValueType,
};
use opentelemetry_proto::tonic::resource::v1::Resource;
use opentelemetry_proto::tonic::trace::v1::span::{Event, Link};
use opentelemetry_proto::tonic::trace::v1::{ResourceSpans, ScopeSpans, Span, Status};
use prost::Message;
use serde::{Deserialize, Serialize};
use serde_json::{json, Value as JsonValue};

// ---------------------------------------------------------------------------
// google.rpc.Status (standard Protobuf wire format + Proto3 JSON mapping)
// ---------------------------------------------------------------------------

#[derive(Clone, PartialEq, ::prost::Message)]
struct GoogleRpcStatus {
    #[prost(int32, tag = "1")]
    pub code: i32,
    #[prost(string, tag = "2")]
    pub message: String,
    #[prost(message, repeated, tag = "3")]
    pub details: Vec<prost_types::Any>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct JsonRpcAny {
    #[serde(rename = "@type", default)]
    type_url: String,
    #[serde(default)]
    value: String,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
struct JsonRpcStatus {
    #[serde(default)]
    code: i32,
    #[serde(default)]
    message: String,
    #[serde(default)]
    details: Vec<JsonRpcAny>,
}

impl JsonRpcStatus {
    fn from_proto(st: &GoogleRpcStatus) -> Self {
        Self {
            code: st.code,
            message: st.message.clone(),
            details: st
                .details
                .iter()
                .map(|d| JsonRpcAny {
                    type_url: d.type_url.clone(),
                    value: base64::engine::general_purpose::STANDARD.encode(&d.value),
                })
                .collect(),
        }
    }

    fn to_proto(&self) -> Result<GoogleRpcStatus> {
        let mut details = Vec::with_capacity(self.details.len());
        for d in &self.details {
            let value = if d.value.is_empty() {
                Vec::new()
            } else {
                base64::engine::general_purpose::STANDARD
                    .decode(&d.value)
                    .context("decoding base64 google.rpc.Status detail value")?
            };
            details.push(prost_types::Any {
                type_url: d.type_url.clone(),
                value,
            });
        }
        Ok(GoogleRpcStatus {
            code: self.code,
            message: self.message.clone(),
            details,
        })
    }
}

// ---------------------------------------------------------------------------
// Canonical Proto3 OTLP/JSON helpers for Metrics & Export Responses
// (opentelemetry-proto 0.31 `with-serde` omits stringified i64/u64 serializers
//  and `#[serde(flatten)]` on Exemplar/ExponentialHistogram/Summary/PartialSuccess,
//  so we validate BOTH direct `opentelemetry-proto` serde AND strict canonical
//  Proto3 OTLP/JSON converting 1:1 into `opentelemetry-proto` structs!)
// ---------------------------------------------------------------------------

mod str_u64 {
    use serde::{self, Deserialize, Deserializer, Serializer};

    pub fn serialize<S: Serializer>(v: &u64, s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(&v.to_string())
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<u64, D::Error> {
        let s = String::deserialize(d)?;
        s.parse::<u64>().map_err(serde::de::Error::custom)
    }
}

mod opt_str_i64 {
    use serde::{self, Deserialize, Deserializer, Serializer};

    pub fn serialize<S: Serializer>(v: &Option<i64>, s: S) -> Result<S::Ok, S::Error> {
        match v {
            Some(n) => s.serialize_str(&n.to_string()),
            None => s.serialize_none(),
        }
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Option<i64>, D::Error> {
        let opt = Option::<String>::deserialize(d)?;
        match opt {
            Some(s) => s.parse::<i64>().map(Some).map_err(serde::de::Error::custom),
            None => Ok(None),
        }
    }
}

mod vec_str_u64 {
    use serde::ser::SerializeSeq;
    use serde::{self, Deserialize, Deserializer, Serializer};

    pub fn serialize<S: Serializer>(v: &[u64], s: S) -> Result<S::Ok, S::Error> {
        let mut seq = s.serialize_seq(Some(v.len()))?;
        for n in v {
            seq.serialize_element(&n.to_string())?;
        }
        seq.end()
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<u64>, D::Error> {
        let ss = Vec::<String>::deserialize(d)?;
        ss.into_iter()
            .map(|s| s.parse::<u64>().map_err(serde::de::Error::custom))
            .collect()
    }
}

mod hex_bytes {
    use serde::{self, Deserialize, Deserializer, Serializer};

    pub fn serialize<S: Serializer>(v: &[u8], s: S) -> Result<S::Ok, S::Error> {
        s.serialize_str(&const_hex::encode(v))
    }

    pub fn deserialize<'de, D: Deserializer<'de>>(d: D) -> Result<Vec<u8>, D::Error> {
        let s = String::deserialize(d)?;
        if s.is_empty() {
            return Ok(Vec::new());
        }
        const_hex::decode(&s).map_err(serde::de::Error::custom)
    }
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalMetricsReq {
    resource_metrics: Vec<CanonicalResourceMetrics>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalResourceMetrics {
    resource: Option<Resource>,
    scope_metrics: Vec<CanonicalScopeMetrics>,
    schema_url: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalScopeMetrics {
    scope: Option<InstrumentationScope>,
    metrics: Vec<CanonicalMetric>,
    schema_url: String,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalMetric {
    name: String,
    description: String,
    unit: String,
    metadata: Vec<KeyValue>,
    #[serde(skip_serializing_if = "Option::is_none")]
    gauge: Option<CanonicalGauge>,
    #[serde(skip_serializing_if = "Option::is_none")]
    sum: Option<CanonicalSum>,
    #[serde(skip_serializing_if = "Option::is_none")]
    histogram: Option<CanonicalHistogram>,
    #[serde(skip_serializing_if = "Option::is_none")]
    exponential_histogram: Option<CanonicalExpHistogram>,
    #[serde(skip_serializing_if = "Option::is_none")]
    summary: Option<CanonicalSummary>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalGauge {
    data_points: Vec<CanonicalNumberDataPoint>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalSum {
    data_points: Vec<CanonicalNumberDataPoint>,
    aggregation_temporality: i32,
    is_monotonic: bool,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalHistogram {
    data_points: Vec<CanonicalHistogramDataPoint>,
    aggregation_temporality: i32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalExpHistogram {
    data_points: Vec<CanonicalExpHistogramDataPoint>,
    aggregation_temporality: i32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalSummary {
    data_points: Vec<CanonicalSummaryDataPoint>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalExemplar {
    filtered_attributes: Vec<KeyValue>,
    #[serde(with = "str_u64")]
    time_unix_nano: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    as_double: Option<f64>,
    #[serde(with = "opt_str_i64", skip_serializing_if = "Option::is_none")]
    as_int: Option<i64>,
    #[serde(with = "hex_bytes")]
    span_id: Vec<u8>,
    #[serde(with = "hex_bytes")]
    trace_id: Vec<u8>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalNumberDataPoint {
    attributes: Vec<KeyValue>,
    #[serde(with = "str_u64")]
    start_time_unix_nano: u64,
    #[serde(with = "str_u64")]
    time_unix_nano: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    as_double: Option<f64>,
    #[serde(with = "opt_str_i64", skip_serializing_if = "Option::is_none")]
    as_int: Option<i64>,
    exemplars: Vec<CanonicalExemplar>,
    flags: u32,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalHistogramDataPoint {
    attributes: Vec<KeyValue>,
    #[serde(with = "str_u64")]
    start_time_unix_nano: u64,
    #[serde(with = "str_u64")]
    time_unix_nano: u64,
    #[serde(with = "str_u64")]
    count: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    sum: Option<f64>,
    #[serde(with = "vec_str_u64")]
    bucket_counts: Vec<u64>,
    explicit_bounds: Vec<f64>,
    exemplars: Vec<CanonicalExemplar>,
    flags: u32,
    #[serde(skip_serializing_if = "Option::is_none")]
    min: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    max: Option<f64>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalBuckets {
    offset: i32,
    #[serde(with = "vec_str_u64")]
    bucket_counts: Vec<u64>,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalExpHistogramDataPoint {
    attributes: Vec<KeyValue>,
    #[serde(with = "str_u64")]
    start_time_unix_nano: u64,
    #[serde(with = "str_u64")]
    time_unix_nano: u64,
    #[serde(with = "str_u64")]
    count: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    sum: Option<f64>,
    scale: i32,
    #[serde(with = "str_u64")]
    zero_count: u64,
    #[serde(skip_serializing_if = "Option::is_none")]
    positive: Option<CanonicalBuckets>,
    #[serde(skip_serializing_if = "Option::is_none")]
    negative: Option<CanonicalBuckets>,
    flags: u32,
    exemplars: Vec<CanonicalExemplar>,
    #[serde(skip_serializing_if = "Option::is_none")]
    min: Option<f64>,
    #[serde(skip_serializing_if = "Option::is_none")]
    max: Option<f64>,
    zero_threshold: f64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalQuantile {
    quantile: f64,
    value: f64,
}

#[derive(Debug, Clone, Default, Serialize, Deserialize)]
#[serde(rename_all = "camelCase", default)]
struct CanonicalSummaryDataPoint {
    attributes: Vec<KeyValue>,
    #[serde(with = "str_u64")]
    start_time_unix_nano: u64,
    #[serde(with = "str_u64")]
    time_unix_nano: u64,
    #[serde(with = "str_u64")]
    count: u64,
    sum: f64,
    quantile_values: Vec<CanonicalQuantile>,
    flags: u32,
}

impl CanonicalExemplar {
    fn from_proto(ex: &Exemplar) -> Self {
        let (as_double, as_int) = match ex.value {
            Some(ExemplarVal::AsDouble(d)) => (Some(d), None),
            Some(ExemplarVal::AsInt(i)) => (None, Some(i)),
            None => (None, None),
        };
        Self {
            filtered_attributes: ex.filtered_attributes.clone(),
            time_unix_nano: ex.time_unix_nano,
            as_double,
            as_int,
            span_id: ex.span_id.clone(),
            trace_id: ex.trace_id.clone(),
        }
    }

    fn to_proto(&self) -> Exemplar {
        let value = match (self.as_int, self.as_double) {
            (Some(i), _) => Some(ExemplarVal::AsInt(i)),
            (None, Some(d)) => Some(ExemplarVal::AsDouble(d)),
            (None, None) => None,
        };
        Exemplar {
            filtered_attributes: self.filtered_attributes.clone(),
            time_unix_nano: self.time_unix_nano,
            span_id: self.span_id.clone(),
            trace_id: self.trace_id.clone(),
            value,
        }
    }
}

impl CanonicalNumberDataPoint {
    fn from_proto(dp: &NumberDataPoint) -> Self {
        let (as_double, as_int) = match dp.value {
            Some(NumberVal::AsDouble(d)) => (Some(d), None),
            Some(NumberVal::AsInt(i)) => (None, Some(i)),
            None => (None, None),
        };
        Self {
            attributes: dp.attributes.clone(),
            start_time_unix_nano: dp.start_time_unix_nano,
            time_unix_nano: dp.time_unix_nano,
            as_double,
            as_int,
            exemplars: dp.exemplars.iter().map(CanonicalExemplar::from_proto).collect(),
            flags: dp.flags,
        }
    }

    fn to_proto(&self) -> NumberDataPoint {
        let value = match (self.as_int, self.as_double) {
            (Some(i), _) => Some(NumberVal::AsInt(i)),
            (None, Some(d)) => Some(NumberVal::AsDouble(d)),
            (None, None) => None,
        };
        NumberDataPoint {
            attributes: self.attributes.clone(),
            start_time_unix_nano: self.start_time_unix_nano,
            time_unix_nano: self.time_unix_nano,
            exemplars: self.exemplars.iter().map(CanonicalExemplar::to_proto).collect(),
            flags: self.flags,
            value,
        }
    }
}

impl CanonicalMetricsReq {
    fn from_proto(req: &ExportMetricsServiceRequest) -> Self {
        Self {
            resource_metrics: req
                .resource_metrics
                .iter()
                .map(|rm| CanonicalResourceMetrics {
                    resource: rm.resource.clone(),
                    schema_url: rm.schema_url.clone(),
                    scope_metrics: rm
                        .scope_metrics
                        .iter()
                        .map(|sm| CanonicalScopeMetrics {
                            scope: sm.scope.clone(),
                            schema_url: sm.schema_url.clone(),
                            metrics: sm
                                .metrics
                                .iter()
                                .map(|m| {
                                    let mut cm = CanonicalMetric {
                                        name: m.name.clone(),
                                        description: m.description.clone(),
                                        unit: m.unit.clone(),
                                        metadata: m.metadata.clone(),
                                        ..Default::default()
                                    };
                                    match &m.data {
                                        Some(MetricData::Gauge(g)) => {
                                            cm.gauge = Some(CanonicalGauge {
                                                data_points: g
                                                    .data_points
                                                    .iter()
                                                    .map(CanonicalNumberDataPoint::from_proto)
                                                    .collect(),
                                            });
                                        }
                                        Some(MetricData::Sum(s)) => {
                                            cm.sum = Some(CanonicalSum {
                                                data_points: s
                                                    .data_points
                                                    .iter()
                                                    .map(CanonicalNumberDataPoint::from_proto)
                                                    .collect(),
                                                aggregation_temporality: s.aggregation_temporality,
                                                is_monotonic: s.is_monotonic,
                                            });
                                        }
                                        Some(MetricData::Histogram(h)) => {
                                            cm.histogram = Some(CanonicalHistogram {
                                                aggregation_temporality: h.aggregation_temporality,
                                                data_points: h
                                                    .data_points
                                                    .iter()
                                                    .map(|dp| CanonicalHistogramDataPoint {
                                                        attributes: dp.attributes.clone(),
                                                        start_time_unix_nano: dp.start_time_unix_nano,
                                                        time_unix_nano: dp.time_unix_nano,
                                                        count: dp.count,
                                                        sum: dp.sum,
                                                        bucket_counts: dp.bucket_counts.clone(),
                                                        explicit_bounds: dp.explicit_bounds.clone(),
                                                        exemplars: dp
                                                            .exemplars
                                                            .iter()
                                                            .map(CanonicalExemplar::from_proto)
                                                            .collect(),
                                                        flags: dp.flags,
                                                        min: dp.min,
                                                        max: dp.max,
                                                    })
                                                    .collect(),
                                            });
                                        }
                                        Some(MetricData::ExponentialHistogram(eh)) => {
                                            cm.exponential_histogram = Some(CanonicalExpHistogram {
                                                aggregation_temporality: eh.aggregation_temporality,
                                                data_points: eh
                                                    .data_points
                                                    .iter()
                                                    .map(|dp| CanonicalExpHistogramDataPoint {
                                                        attributes: dp.attributes.clone(),
                                                        start_time_unix_nano: dp.start_time_unix_nano,
                                                        time_unix_nano: dp.time_unix_nano,
                                                        count: dp.count,
                                                        sum: dp.sum,
                                                        scale: dp.scale,
                                                        zero_count: dp.zero_count,
                                                        positive: dp.positive.as_ref().map(|b| {
                                                            CanonicalBuckets {
                                                                offset: b.offset,
                                                                bucket_counts: b
                                                                    .bucket_counts
                                                                    .clone(),
                                                            }
                                                        }),
                                                        negative: dp.negative.as_ref().map(|b| {
                                                            CanonicalBuckets {
                                                                offset: b.offset,
                                                                bucket_counts: b
                                                                    .bucket_counts
                                                                    .clone(),
                                                            }
                                                        }),
                                                        flags: dp.flags,
                                                        exemplars: dp
                                                            .exemplars
                                                            .iter()
                                                            .map(CanonicalExemplar::from_proto)
                                                            .collect(),
                                                        min: dp.min,
                                                        max: dp.max,
                                                        zero_threshold: dp.zero_threshold,
                                                    })
                                                    .collect(),
                                            });
                                        }
                                        Some(MetricData::Summary(s)) => {
                                            cm.summary = Some(CanonicalSummary {
                                                data_points: s
                                                    .data_points
                                                    .iter()
                                                    .map(|dp| CanonicalSummaryDataPoint {
                                                        attributes: dp.attributes.clone(),
                                                        start_time_unix_nano: dp.start_time_unix_nano,
                                                        time_unix_nano: dp.time_unix_nano,
                                                        count: dp.count,
                                                        sum: dp.sum,
                                                        quantile_values: dp
                                                            .quantile_values
                                                            .iter()
                                                            .map(|q| CanonicalQuantile {
                                                                quantile: q.quantile,
                                                                value: q.value,
                                                            })
                                                            .collect(),
                                                        flags: dp.flags,
                                                    })
                                                    .collect(),
                                            });
                                        }
                                        None => {}
                                    }
                                    cm
                                })
                                .collect(),
                        })
                        .collect(),
                })
                .collect(),
        }
    }

    fn to_proto(&self) -> ExportMetricsServiceRequest {
        ExportMetricsServiceRequest {
            resource_metrics: self
                .resource_metrics
                .iter()
                .map(|rm| ResourceMetrics {
                    resource: rm.resource.clone(),
                    schema_url: rm.schema_url.clone(),
                    scope_metrics: rm
                        .scope_metrics
                        .iter()
                        .map(|sm| ScopeMetrics {
                            scope: sm.scope.clone(),
                            schema_url: sm.schema_url.clone(),
                            metrics: sm
                                .metrics
                                .iter()
                                .map(|m| {
                                    let data = if let Some(g) = &m.gauge {
                                        Some(MetricData::Gauge(Gauge {
                                            data_points: g
                                                .data_points
                                                .iter()
                                                .map(CanonicalNumberDataPoint::to_proto)
                                                .collect(),
                                        }))
                                    } else if let Some(s) = &m.sum {
                                        Some(MetricData::Sum(Sum {
                                            data_points: s
                                                .data_points
                                                .iter()
                                                .map(CanonicalNumberDataPoint::to_proto)
                                                .collect(),
                                            aggregation_temporality: s.aggregation_temporality,
                                            is_monotonic: s.is_monotonic,
                                        }))
                                    } else if let Some(h) = &m.histogram {
                                        Some(MetricData::Histogram(Histogram {
                                            aggregation_temporality: h.aggregation_temporality,
                                            data_points: h
                                                .data_points
                                                .iter()
                                                .map(|dp| HistogramDataPoint {
                                                    attributes: dp.attributes.clone(),
                                                    start_time_unix_nano: dp.start_time_unix_nano,
                                                    time_unix_nano: dp.time_unix_nano,
                                                    count: dp.count,
                                                    sum: dp.sum,
                                                    bucket_counts: dp.bucket_counts.clone(),
                                                    explicit_bounds: dp.explicit_bounds.clone(),
                                                    exemplars: dp
                                                        .exemplars
                                                        .iter()
                                                        .map(CanonicalExemplar::to_proto)
                                                        .collect(),
                                                    flags: dp.flags,
                                                    min: dp.min,
                                                    max: dp.max,
                                                })
                                                .collect(),
                                        }))
                                    } else if let Some(eh) = &m.exponential_histogram {
                                        Some(MetricData::ExponentialHistogram(
                                            ExponentialHistogram {
                                                aggregation_temporality: eh.aggregation_temporality,
                                                data_points: eh
                                                    .data_points
                                                    .iter()
                                                    .map(|dp| ExponentialHistogramDataPoint {
                                                        attributes: dp.attributes.clone(),
                                                        start_time_unix_nano: dp
                                                            .start_time_unix_nano,
                                                        time_unix_nano: dp.time_unix_nano,
                                                        count: dp.count,
                                                        sum: dp.sum,
                                                        scale: dp.scale,
                                                        zero_count: dp.zero_count,
                                                        positive: dp.positive.as_ref().map(|b| {
                                                            Buckets {
                                                                offset: b.offset,
                                                                bucket_counts: b
                                                                    .bucket_counts
                                                                    .clone(),
                                                            }
                                                        }),
                                                        negative: dp.negative.as_ref().map(|b| {
                                                            Buckets {
                                                                offset: b.offset,
                                                                bucket_counts: b
                                                                    .bucket_counts
                                                                    .clone(),
                                                            }
                                                        }),
                                                        flags: dp.flags,
                                                        exemplars: dp
                                                            .exemplars
                                                            .iter()
                                                            .map(CanonicalExemplar::to_proto)
                                                            .collect(),
                                                        min: dp.min,
                                                        max: dp.max,
                                                        zero_threshold: dp.zero_threshold,
                                                    })
                                                    .collect(),
                                            },
                                        ))
                                    } else if let Some(s) = &m.summary {
                                        Some(MetricData::Summary(Summary {
                                            data_points: s
                                                .data_points
                                                .iter()
                                                .map(|dp| SummaryDataPoint {
                                                    attributes: dp.attributes.clone(),
                                                    start_time_unix_nano: dp.start_time_unix_nano,
                                                    time_unix_nano: dp.time_unix_nano,
                                                    count: dp.count,
                                                    sum: dp.sum,
                                                    quantile_values: dp
                                                        .quantile_values
                                                        .iter()
                                                        .map(|q| ValueAtQuantile {
                                                            quantile: q.quantile,
                                                            value: q.value,
                                                        })
                                                        .collect(),
                                                    flags: dp.flags,
                                                })
                                                .collect(),
                                        }))
                                    } else {
                                        None
                                    };
                                    Metric {
                                        name: m.name.clone(),
                                        description: m.description.clone(),
                                        unit: m.unit.clone(),
                                        metadata: m.metadata.clone(),
                                        data,
                                    }
                                })
                                .collect(),
                        })
                        .collect(),
                })
                .collect(),
        }
    }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

fn hex_encode(bytes: &[u8]) -> String {
    const_hex::encode(bytes)
}

fn hex_decode(hex: &str) -> Vec<u8> {
    const_hex::decode(hex).expect("valid hex literal")
}

fn kv_str(k: &str, v: &str) -> KeyValue {
    KeyValue {
        key: k.to_string(),
        value: Some(AnyValue {
            value: Some(AnyVal::StringValue(v.to_string())),
        }),
    }
}

fn kv_int(k: &str, v: i64) -> KeyValue {
    KeyValue {
        key: k.to_string(),
        value: Some(AnyValue {
            value: Some(AnyVal::IntValue(v)),
        }),
    }
}

fn kv_double(k: &str, v: f64) -> KeyValue {
    KeyValue {
        key: k.to_string(),
        value: Some(AnyValue {
            value: Some(AnyVal::DoubleValue(v)),
        }),
    }
}

fn kv_bool(k: &str, v: bool) -> KeyValue {
    KeyValue {
        key: k.to_string(),
        value: Some(AnyValue {
            value: Some(AnyVal::BoolValue(v)),
        }),
    }
}

fn kv_bytes(k: &str, v: Vec<u8>) -> KeyValue {
    KeyValue {
        key: k.to_string(),
        value: Some(AnyValue {
            value: Some(AnyVal::BytesValue(v)),
        }),
    }
}

fn attrs_to_map(kvs: &[KeyValue]) -> BTreeMap<String, Option<AnyVal>> {
    let mut m = BTreeMap::new();
    for kv in kvs {
        m.insert(
            kv.key.clone(),
            kv.value.as_ref().and_then(|av| av.value.clone()),
        );
    }
    m
}

fn assert_str_attr(map: &BTreeMap<String, Option<AnyVal>>, key: &str, expected: &str) -> Result<()> {
    match map.get(key) {
        Some(Some(AnyVal::StringValue(s))) if s == expected => Ok(()),
        other => bail!("attr {key:?}: expected StringValue({expected:?}), got {other:?}"),
    }
}

fn assert_int_attr(map: &BTreeMap<String, Option<AnyVal>>, key: &str, expected: i64) -> Result<()> {
    match map.get(key) {
        Some(Some(AnyVal::IntValue(v))) if *v == expected => Ok(()),
        other => bail!("attr {key:?}: expected IntValue({expected}), got {other:?}"),
    }
}

fn assert_double_attr(
    map: &BTreeMap<String, Option<AnyVal>>,
    key: &str,
    expected: f64,
) -> Result<()> {
    match map.get(key) {
        Some(Some(AnyVal::DoubleValue(v))) if (*v - expected).abs() < 1e-12 => Ok(()),
        other => bail!("attr {key:?}: expected DoubleValue({expected}), got {other:?}"),
    }
}

fn assert_bool_attr(
    map: &BTreeMap<String, Option<AnyVal>>,
    key: &str,
    expected: bool,
) -> Result<()> {
    match map.get(key) {
        Some(Some(AnyVal::BoolValue(v))) if *v == expected => Ok(()),
        other => bail!("attr {key:?}: expected BoolValue({expected}), got {other:?}"),
    }
}

fn assert_bytes_attr(
    map: &BTreeMap<String, Option<AnyVal>>,
    key: &str,
    expected: &[u8],
) -> Result<()> {
    match map.get(key) {
        Some(Some(AnyVal::BytesValue(v))) if v.as_slice() == expected => Ok(()),
        other => bail!("attr {key:?}: expected BytesValue({expected:?}), got {other:?}"),
    }
}

fn verify_partial_success_json(
    json_str: &str,
    rejected_key: &str,
    expected_rejected: i64,
    expected_msg: &str,
) -> Result<()> {
    let val: JsonValue = serde_json::from_str(json_str).context("parsing export response JSON")?;
    let obj = val.as_object().context("export response JSON not object")?;
    if expected_rejected == 0 && expected_msg.is_empty() {
        if obj.contains_key("partialSuccess") {
            bail!("expected empty export response JSON, got {json_str}");
        }
        return Ok(());
    }
    let ps = obj
        .get("partialSuccess")
        .and_then(|v| v.as_object())
        .context("missing partialSuccess object in export response JSON")?;

    if expected_rejected > 0 {
        let raw = ps
            .get(rejected_key)
            .and_then(|v| v.as_str())
            .with_context(|| {
                format!("expected canonical string {rejected_key:?} in export response JSON: {json_str}")
            })?;
        let parsed: i64 = raw.parse().context("parsing rejected count string")?;
        if parsed != expected_rejected {
            bail!("expected {rejected_key}={expected_rejected}, got {parsed}");
        }
    } else if let Some(v) = ps.get(rejected_key) {
        bail!("expected omitted {rejected_key} when 0, got {v}");
    }

    let msg = ps.get("errorMessage").and_then(|v| v.as_str()).unwrap_or("");
    if msg != expected_msg {
        bail!("expected errorMessage={expected_msg:?}, got {msg:?}");
    }
    Ok(())
}

// ---------------------------------------------------------------------------
// Direction 1: Verify Crystal-encoded OTLP/Protobuf AND OTLP/JSON payloads
// ---------------------------------------------------------------------------

fn verify_crystal(dir: &Path) -> Result<()> {
    // =======================================================================
    // 1. TRACES (Protobuf + OTLP/JSON direct opentelemetry-proto serde!)
    // =======================================================================
    let traces_pb_bytes = fs::read(dir.join("traces.pb")).context("reading traces.pb")?;
    let trace_req = ExportTraceServiceRequest::decode(traces_pb_bytes.as_slice())
        .context("decoding Crystal traces.pb")?;

    let traces_json_str = fs::read_to_string(dir.join("traces.json")).context("reading traces.json")?;
    let trace_req_json: ExportTraceServiceRequest =
        serde_json::from_str(&traces_json_str).context("decoding Crystal traces.json via opentelemetry-proto with-serde")?;

    if trace_req_json != trace_req {
        bail!(
            "Crystal traces.json decoded via opentelemetry-proto differs from traces.pb!\nPB:   {trace_req:#?}\nJSON: {trace_req_json:#?}"
        );
    }

    // Verify traces_unset_any.pb (Protobuf-only unset AnyValue distinction)
    let traces_unset_bytes =
        fs::read(dir.join("traces_unset_any.pb")).context("reading traces_unset_any.pb")?;
    let traces_unset = ExportTraceServiceRequest::decode(traces_unset_bytes.as_slice())
        .context("decoding Crystal traces_unset_any.pb")?;
    let unset_attrs = attrs_to_map(&traces_unset.resource_spans[0].scope_spans[0].spans[0].attributes);
    match unset_attrs.get("val.unset") {
        Some(None) => {}
        other => bail!("expected val.unset => None, got {other:?}"),
    }
    assert_str_attr(&unset_attrs, "str.empty", "")?;
    assert_bytes_attr(&unset_attrs, "bytes.empty", &[])?;

    if trace_req.resource_spans.len() != 2 {
        bail!(
            "expected 2 ResourceSpans, got {}",
            trace_req.resource_spans.len()
        );
    }
    let rs0 = &trace_req.resource_spans[0];
    let res0 = rs0.resource.as_ref().context("missing resource[0]")?;
    let res0_attrs = attrs_to_map(&res0.attributes);
    assert_str_attr(&res0_attrs, "service.name", "checkout-api")?;
    assert_int_attr(&res0_attrs, "process.pid", 4242)?;
    if res0.dropped_attributes_count != 1 {
        bail!("resource[0].dropped_attributes_count mismatch: {}", res0.dropped_attributes_count);
    }
    if res0.entity_refs.len() != 1
        || res0.entity_refs[0].r#type != "service"
        || res0.entity_refs[0].id_keys != vec!["service.name"]
        || res0.entity_refs[0].description_keys != vec!["process.pid"]
    {
        bail!("resource[0].entity_refs mismatch: {:?}", res0.entity_refs);
    }
    if rs0.schema_url != "https://opentelemetry.io/schemas/1.28.0" {
        bail!("rs0.schema_url mismatch: {:?}", rs0.schema_url);
    }
    if rs0.scope_spans.len() != 2 {
        bail!("expected 2 ScopeSpans in rs0, got {}", rs0.scope_spans.len());
    }

    let ss0 = &rs0.scope_spans[0];
    let sc0 = ss0.scope.as_ref().context("missing scope[0]")?;
    if sc0.name != "otlp.http"
        || sc0.version != "2.1.0"
        || sc0.dropped_attributes_count != 2
    {
        bail!("scope[0] mismatch: {sc0:?}");
    }
    let sc0_attrs = attrs_to_map(&sc0.attributes);
    assert_bool_attr(&sc0_attrs, "scope.flag", true)?;

    let sp0 = &ss0.spans[0];
    if hex_encode(&sp0.trace_id) != "0102030405060708090a0b0c0d0e0f10"
        || hex_encode(&sp0.span_id) != "1112131415161718"
        || !sp0.parent_span_id.is_empty()
        || sp0.trace_state != "rojo=00f067aa0ba902b7"
        || sp0.name != "POST /checkout"
        || sp0.kind != 2
        || sp0.start_time_unix_nano != 1_700_000_000_000_000_000
        || sp0.end_time_unix_nano != 1_700_000_000_045_000_000
        || sp0.flags != 257
        || sp0.dropped_attributes_count != 3
        || sp0.dropped_events_count != 1
        || sp0.dropped_links_count != 2
    {
        bail!("sp0 metadata mismatch: {sp0:?}");
    }

    let sp0_attrs = attrs_to_map(&sp0.attributes);
    assert_str_attr(&sp0_attrs, "http.request.method", "POST")?;
    assert_str_attr(&sp0_attrs, "str.empty", "")?;
    assert_bool_attr(&sp0_attrs, "cart.express", true)?;
    assert_bool_attr(&sp0_attrs, "cart.gift", false)?;
    assert_int_attr(&sp0_attrs, "http.response.status_code", 201)?;
    assert_int_attr(&sp0_attrs, "int.zero", 0)?;
    assert_int_attr(&sp0_attrs, "int.neg", -9_000_000_000_000)?;
    assert_double_attr(&sp0_attrs, "cart.total", 149.95)?;
    assert_double_attr(&sp0_attrs, "double.zero", 0.0)?;
    assert_bytes_attr(&sp0_attrs, "payload.sig", &[0x00, 0x01, 0xFE, 0xFF])?;
    assert_bytes_attr(&sp0_attrs, "bytes.empty", &[])?;

    match sp0_attrs.get("arr.nested") {
        Some(Some(AnyVal::ArrayValue(arr))) => {
            if arr.values.len() != 3 {
                bail!("arr.nested expected 3 items, got {}", arr.values.len());
            }
            match &arr.values[0].value {
                Some(AnyVal::StringValue(s)) if s == "x" => {}
                other => bail!("arr.nested[0] mismatch: {other:?}"),
            }
            match &arr.values[1].value {
                Some(AnyVal::IntValue(7)) => {}
                other => bail!("arr.nested[1] mismatch: {other:?}"),
            }
            match &arr.values[2].value {
                Some(AnyVal::ArrayValue(inner)) => {
                    if inner.values.len() != 2 {
                        bail!("arr.nested[2] expected 2 items, got {}", inner.values.len());
                    }
                    match &inner.values[1].value {
                        Some(AnyVal::BytesValue(b)) if b == &[0xAB, 0xCD] => {}
                        other => bail!("arr.nested[2][1] mismatch: {other:?}"),
                    }
                }
                other => bail!("arr.nested[2] mismatch: {other:?}"),
            }
        }
        other => bail!("arr.nested mismatch: {other:?}"),
    }

    match sp0_attrs.get("kv.nested") {
        Some(Some(AnyVal::KvlistValue(kvl))) => {
            let km = attrs_to_map(&kvl.values);
            assert_str_attr(&km, "inner.str", "v")?;
            match km.get("inner.map") {
                Some(Some(AnyVal::KvlistValue(deep))) => {
                    let dm = attrs_to_map(&deep.values);
                    assert_int_attr(&dm, "deep", 99)?;
                }
                other => bail!("kv.nested.inner.map mismatch: {other:?}"),
            }
        }
        other => bail!("kv.nested mismatch: {other:?}"),
    }

    if sp0.events.len() != 1
        || sp0.events[0].name != "payment.authorized"
        || sp0.events[0].dropped_attributes_count != 1
    {
        bail!("sp0.events mismatch: {:?}", sp0.events);
    }
    if sp0.links.len() != 1
        || hex_encode(&sp0.links[0].trace_id) != "a0a1a2a3a4a5a6a7a8a9aaabacadaeaf"
        || hex_encode(&sp0.links[0].span_id) != "b0b1b2b3b4b5b6b7"
        || sp0.links[0].dropped_attributes_count != 2
        || sp0.links[0].flags != 1
    {
        bail!("sp0.links mismatch: {:?}", sp0.links);
    }
    let st0 = sp0.status.as_ref().context("missing sp0 status")?;
    if st0.code != 1 || st0.message != "created" {
        bail!("sp0.status mismatch: {st0:?}");
    }

    // Second scope & second resource checks
    let ss1 = &rs0.scope_spans[1];
    if ss1.spans[0].status.as_ref().map(|s| s.code) != Some(2) {
        bail!("ss1.spans[0] status mismatch: {:?}", ss1.spans[0].status);
    }
    let rs1 = &trace_req.resource_spans[1];
    if rs1.scope_spans[0].spans[0].kind != 5 || rs1.scope_spans[0].spans[0].status.is_some() {
        bail!("rs1 span mismatch: {:?}", rs1.scope_spans[0].spans[0]);
    }

    // =======================================================================
    // 2. METRICS (Protobuf + direct opentelemetry-proto serde + full canonical OTLP/JSON)
    // =======================================================================
    let metrics_pb_bytes = fs::read(dir.join("metrics.pb")).context("reading metrics.pb")?;
    let metrics_req = ExportMetricsServiceRequest::decode(metrics_pb_bytes.as_slice())
        .context("decoding Crystal metrics.pb")?;

    // 2a. Full canonical OTLP/JSON -> convert to opentelemetry-proto struct & assert exact equality!
    let metrics_json_str =
        fs::read_to_string(dir.join("metrics.json")).context("reading metrics.json")?;
    let metrics_canon: CanonicalMetricsReq =
        serde_json::from_str(&metrics_json_str).context("decoding Crystal canonical metrics.json")?;
    let metrics_from_json = metrics_canon.to_proto();
    if metrics_from_json != metrics_req {
        bail!(
            "Crystal metrics.json differs from metrics.pb!\nPB:   {metrics_req:#?}\nJSON: {metrics_from_json:#?}"
        );
    }

    // 2b. Direct opentelemetry-proto `with-serde` deserialization of Gauge+Sum (AsDouble) subset
    let metrics_serde_json = fs::read_to_string(dir.join("metrics_serde.json"))
        .context("reading metrics_serde.json")?;
    let metrics_serde: ExportMetricsServiceRequest = serde_json::from_str(&metrics_serde_json)
        .context("decoding Crystal metrics_serde.json directly via opentelemetry-proto with-serde")?;
    if metrics_serde.resource_metrics.len() != 1
        || metrics_serde.resource_metrics[0].scope_metrics[0].metrics.len() != 2
    {
        bail!("metrics_serde.json structure mismatch: {metrics_serde:#?}");
    }

    // Verify all 5 metric types + AsInt vs AsDouble + optional sum/min/max + negative ZigZag scale/offset
    let sm = &metrics_req.resource_metrics[0].scope_metrics[0];
    if sm.metrics.len() != 5 {
        bail!("expected 5 metrics, got {}", sm.metrics.len());
    }
    for m in &sm.metrics {
        match m.name.as_str() {
            "system.cpu.utilization" => {
                let Some(MetricData::Gauge(g)) = &m.data else {
                    bail!("expected Gauge for {}", m.name);
                };
                if g.data_points.len() != 2 {
                    bail!("expected 2 gauge datapoints");
                }
                assert!(matches!(g.data_points[0].value, Some(NumberVal::AsDouble(v)) if (v - 0.725).abs() < 1e-12));
                assert!(matches!(g.data_points[1].value, Some(NumberVal::AsInt(-42))));
                // Verify Exemplars preserve AsDouble vs AsInt!
                let exs = &g.data_points[0].exemplars;
                if exs.len() != 2 {
                    bail!("expected 2 gauge exemplars, got {}", exs.len());
                }
                assert!(matches!(exs[0].value, Some(ExemplarVal::AsDouble(v)) if (v - 0.725).abs() < 1e-12));
                assert!(matches!(exs[1].value, Some(ExemplarVal::AsInt(-7))));
            }
            "http.server.requests" => {
                let Some(MetricData::Sum(s)) = &m.data else {
                    bail!("expected Sum for {}", m.name);
                };
                if s.aggregation_temporality != AggregationTemporality::Cumulative as i32
                    || !s.is_monotonic
                {
                    bail!("sum temporality/monotonic mismatch");
                }
                assert!(matches!(s.data_points[0].value, Some(NumberVal::AsInt(142))));
                assert!(matches!(s.data_points[1].value, Some(NumberVal::AsInt(0))));
                assert!(matches!(
                    s.data_points[0].exemplars[0].value,
                    Some(ExemplarVal::AsInt(0))
                ));
            }
            "http.server.duration" => {
                let Some(MetricData::Histogram(h)) = &m.data else {
                    bail!("expected Histogram for {}", m.name);
                };
                if h.data_points.len() != 2 {
                    bail!("expected 2 histogram datapoints");
                }
                let dp0 = &h.data_points[0];
                if dp0.count != 10
                    || dp0.sum != Some(245.5)
                    || dp0.min != Some(0.0)
                    || dp0.max != Some(98.75)
                    || dp0.bucket_counts != vec![2, 5, 2, 1]
                    || dp0.explicit_bounds != vec![10.0, 50.0, 100.0]
                {
                    bail!("histogram dp0 mismatch: {dp0:?}");
                }
                let dp1 = &h.data_points[1];
                if dp1.sum.is_some() || dp1.min.is_some() || dp1.max.is_some() {
                    bail!("histogram dp1 expected None sum/min/max, got {dp1:?}");
                }
            }
            "http.server.duration.exp" => {
                let Some(MetricData::ExponentialHistogram(eh)) = &m.data else {
                    bail!("expected ExponentialHistogram for {}", m.name);
                };
                let dp = &eh.data_points[0];
                if dp.scale != -2
                    || dp.zero_count != 3
                    || (dp.zero_threshold - 0.001).abs() > 1e-12
                    || dp.positive.as_ref().map(|b| (b.offset, b.bucket_counts.clone()))
                        != Some((-5, vec![1, 4, 6]))
                    || dp.negative.as_ref().map(|b| (b.offset, b.bucket_counts.clone()))
                        != Some((-3, vec![2]))
                {
                    bail!("exp histogram dp mismatch: {dp:?}");
                }
            }
            "rpc.latency.summary" => {
                let Some(MetricData::Summary(s)) = &m.data else {
                    bail!("expected Summary for {}", m.name);
                };
                let dp = &s.data_points[0];
                if dp.count != 100
                    || (dp.sum - 2500.0).abs() > 1e-12
                    || dp.quantile_values.len() != 2
                    || (dp.quantile_values[0].quantile - 0.5).abs() > 1e-12
                    || (dp.quantile_values[1].value - 120.5).abs() > 1e-12
                {
                    bail!("summary dp mismatch: {dp:?}");
                }
            }
            other => bail!("unexpected metric name: {other:?}"),
        }
    }

    // =======================================================================
    // 3. LOGS (Protobuf + OTLP/JSON direct opentelemetry-proto serde!)
    // =======================================================================
    let logs_pb_bytes = fs::read(dir.join("logs.pb")).context("reading logs.pb")?;
    let logs_req = ExportLogsServiceRequest::decode(logs_pb_bytes.as_slice())
        .context("decoding Crystal logs.pb")?;

    let logs_json_str = fs::read_to_string(dir.join("logs.json")).context("reading logs.json")?;
    let logs_req_json: ExportLogsServiceRequest = serde_json::from_str(&logs_json_str)
        .context("decoding Crystal logs.json via opentelemetry-proto with-serde")?;

    if logs_req_json != logs_req {
        bail!(
            "Crystal logs.json decoded via opentelemetry-proto differs from logs.pb!\nPB:   {logs_req:#?}\nJSON: {logs_req_json:#?}"
        );
    }

    let recs = &logs_req.resource_logs[0].scope_logs[0].log_records;
    if recs.len() != 3 {
        bail!("expected 3 log records, got {}", recs.len());
    }
    if recs[0].severity_number != 15 // WARN3
        || recs[0].severity_text != "WARN3"
        || recs[0].event_name != "invoice.failed"
        || recs[0].dropped_attributes_count != 4
        || recs[0].flags != 1
        || hex_encode(&recs[0].trace_id) != "0102030405060708090a0b0c0d0e0f10"
        || hex_encode(&recs[0].span_id) != "2122232425262728"
    {
        bail!("logs[0] mismatch: {:?}", recs[0]);
    }
    match recs[1].body.as_ref().and_then(|b| b.value.as_ref()) {
        Some(AnyVal::KvlistValue(kvl)) => {
            let bm = attrs_to_map(&kvl.values);
            assert_str_attr(&bm, "action", "reconcile")?;
            assert_int_attr(&bm, "processed", 42)?;
            assert_bytes_attr(&bm, "raw", &[0xCA, 0xFE])?;
        }
        other => bail!("logs[1] body expected KvlistValue, got {other:?}"),
    }
    if recs[2].body.is_some() || recs[2].severity_number != 24 {
        bail!("logs[2] expected None body & FATAL4(24), got {:?}", recs[2]);
    }

    // =======================================================================
    // 4. PROFILES (Protobuf v0.31 via opentelemetry-proto profiles::v1development!)
    // =======================================================================
    let profiles_pb_bytes = fs::read(dir.join("profiles.pb")).context("reading profiles.pb")?;
    let profiles_req = ExportProfilesServiceRequest::decode(profiles_pb_bytes.as_slice())
        .context("decoding Crystal profiles.pb")?;

    let dict = profiles_req
        .dictionary
        .as_ref()
        .context("missing ProfilesDictionary")?;
    if dict.string_table.get(3).map(String::as_str) != Some("pg_query")
        || dict.mapping_table.len() != 2
        || dict.mapping_table[1].memory_start != 0x1000
        || dict.mapping_table[1].memory_limit != 0x5000
        || dict.mapping_table[1].file_offset != 0x100
        || dict.mapping_table[1].filename_strindex != 7
        || dict.mapping_table[1].attribute_indices != vec![1]
        || dict.location_table.len() != 3
        || dict.location_table[1].address != 0x1234
        || dict.location_table[1].line[0].function_index != 1
        || dict.location_table[1].line[0].line != 42
        || dict.location_table[1].line[0].column != 8
        || dict.function_table.len() != 3
        || dict.function_table[1].name_strindex != 3
        || dict.function_table[2].start_line != 90
        || dict.link_table.len() != 2
        || hex_encode(&dict.link_table[1].trace_id) != "abcdef0123456789abcdef0123456789"
        || hex_encode(&dict.link_table[1].span_id) != "1122334455667788"
        || dict.attribute_table.len() != 2
        || dict.attribute_table[1].key_strindex != 6
        || dict.attribute_table[1].unit_strindex != 8
        || dict.stack_table.len() != 2
        || dict.stack_table[1].location_indices != vec![1, 2]
    {
        bail!("ProfilesDictionary mismatch: {dict:#?}");
    }
    let prof = &profiles_req.resource_profiles[0].scope_profiles[0].profiles[0];
    let st = prof.sample_type.as_ref().context("missing Profile.sample_type")?;
    if st.type_strindex != 1
        || st.unit_strindex != 2
        || st.aggregation_temporality != ProfileTemporality::Delta as i32
    {
        bail!("Profile.sample_type mismatch: {st:?}");
    }
    if prof.sample.len() != 1
        || prof.sample[0].stack_index != 1
        || prof.sample[0].values != vec![42_000_000, 12]
        || prof.sample[0].attribute_indices != vec![1]
        || prof.sample[0].link_index != 1
        || prof.sample[0].timestamps_unix_nano != vec![1_700_000_050_000_000_000]
        || prof.time_unix_nano != 1_700_000_050_000_000_000
        || prof.duration_nano != 10_000_000_000
        || prof.period != 10_000_000
        || hex_encode(&prof.profile_id) != "00112233445566778899aabbccddeeff"
        || prof.dropped_attributes_count != 1
        || prof.original_payload_format != "pprof"
        || prof.original_payload != vec![0x1F, 0x8B, 0x08]
        || prof.attribute_indices != vec![1]
    {
        bail!("Profile mismatch: {prof:#?}");
    }

    // =======================================================================
    // 5. EXPORT RESPONSES (Protobuf + JSON for all 4 signals, ok + partial + warning)
    // =======================================================================
    // Traces
    let tr_ok = ExportTraceServiceResponse::decode(
        fs::read(dir.join("resp_traces_ok.pb"))?.as_slice(),
    )?;
    if tr_ok.partial_success.is_some() {
        bail!("expected None partial_success for resp_traces_ok.pb");
    }
    verify_partial_success_json(
        &fs::read_to_string(dir.join("resp_traces_ok.json"))?,
        "rejectedSpans",
        0,
        "",
    )?;
    let tr_ps = ExportTraceServiceResponse::decode(
        fs::read(dir.join("resp_traces_partial.pb"))?.as_slice(),
    )?;
    let ps = tr_ps.partial_success.context("missing trace partial_success")?;
    if ps.rejected_spans != 7 || ps.error_message != "invalid spans" {
        bail!("trace partial_success mismatch: {ps:?}");
    }
    verify_partial_success_json(
        &fs::read_to_string(dir.join("resp_traces_partial.json"))?,
        "rejectedSpans",
        7,
        "invalid spans",
    )?;

    // Metrics (including warning-only rejected=0 + non-empty message)
    let mr_ps = ExportMetricsServiceResponse::decode(
        fs::read(dir.join("resp_metrics_partial.pb"))?.as_slice(),
    )?;
    let ps = mr_ps.partial_success.context("missing metrics partial_success")?;
    if ps.rejected_data_points != 13 || ps.error_message != "dropped datapoints" {
        bail!("metrics partial_success mismatch: {ps:?}");
    }
    verify_partial_success_json(
        &fs::read_to_string(dir.join("resp_metrics_partial.json"))?,
        "rejectedDataPoints",
        13,
        "dropped datapoints",
    )?;
    let mr_warn = ExportMetricsServiceResponse::decode(
        fs::read(dir.join("resp_metrics_warn.pb"))?.as_slice(),
    )?;
    let ps = mr_warn.partial_success.context("missing metrics warning partial_success")?;
    if ps.rejected_data_points != 0 || ps.error_message != "deprecated unit" {
        bail!("metrics warn partial_success mismatch: {ps:?}");
    }
    verify_partial_success_json(
        &fs::read_to_string(dir.join("resp_metrics_warn.json"))?,
        "rejectedDataPoints",
        0,
        "deprecated unit",
    )?;

    // Logs
    let lr_ps = ExportLogsServiceResponse::decode(
        fs::read(dir.join("resp_logs_partial.pb"))?.as_slice(),
    )?;
    let ps = lr_ps.partial_success.context("missing logs partial_success")?;
    if ps.rejected_log_records != 4 || ps.error_message != "invalid severity" {
        bail!("logs partial_success mismatch: {ps:?}");
    }
    verify_partial_success_json(
        &fs::read_to_string(dir.join("resp_logs_partial.json"))?,
        "rejectedLogRecords",
        4,
        "invalid severity",
    )?;

    // Profiles
    let pr_ps = ExportProfilesServiceResponse::decode(
        fs::read(dir.join("resp_profiles_partial.pb"))?.as_slice(),
    )?;
    let ps = pr_ps
        .partial_success
        .context("missing profiles partial_success")?;
    if ps.rejected_profiles != 2 || ps.error_message != "missing dictionary" {
        bail!("profiles partial_success mismatch: {ps:?}");
    }
    verify_partial_success_json(
        &fs::read_to_string(dir.join("resp_profiles_partial.json"))?,
        "rejectedProfiles",
        2,
        "missing dictionary",
    )?;

    // =======================================================================
    // 6. google.rpc.Status (Protobuf + JSON)
    // =======================================================================
    let rpc_pb = GoogleRpcStatus::decode(fs::read(dir.join("rpc_status.pb"))?.as_slice())
        .context("decoding Crystal rpc_status.pb")?;
    let rpc_json_raw: JsonRpcStatus = serde_json::from_str(
        &fs::read_to_string(dir.join("rpc_status.json")).context("reading rpc_status.json")?,
    )
    .context("decoding Crystal rpc_status.json")?;
    let rpc_from_json = rpc_json_raw.to_proto()?;
    if rpc_from_json != rpc_pb {
        bail!("Crystal rpc_status.json differs from rpc_status.pb: {rpc_pb:?} vs {rpc_from_json:?}");
    }
    if rpc_pb.code != 8
        || rpc_pb.message != "quota exceeded"
        || rpc_pb.details.len() != 1
        || rpc_pb.details[0].type_url != "type.googleapis.com/google.rpc.RetryInfo"
        || rpc_pb.details[0].value != vec![0x0A, 0x02, 0x08, 0x05]
    {
        bail!("google.rpc.Status mismatch: {rpc_pb:?}");
    }

    let report = json!({
        "command": "verify-crystal",
        "status": "ok",
        "traces_resources": trace_req.resource_spans.len(),
        "metrics_verified": sm.metrics.len(),
        "logs_verified": recs.len(),
        "profiles_verified": profiles_req.resource_profiles[0].scope_profiles[0].profiles.len(),
        "export_responses_verified": 6,
        "rpc_status_verified": true,
    });
    println!("{}", serde_json::to_string_pretty(&report)?);
    Ok(())
}

// ---------------------------------------------------------------------------
// Direction 2: Generate Rust opentelemetry-proto 0.31 Protobuf + JSON payloads
// ---------------------------------------------------------------------------

fn generate_rust(dir: &Path) -> Result<()> {
    // 1. Traces (Protobuf + direct opentelemetry-proto serde JSON)
    let trace_req = ExportTraceServiceRequest {
        resource_spans: vec![
            ResourceSpans {
                resource: Some(Resource {
                    attributes: vec![
                        kv_str("service.name", "rust-ingestor"),
                        kv_str("service.namespace", "analytics"),
                        kv_int("host.cpu.count", 16),
                    ],
                    dropped_attributes_count: 1,
                    entity_refs: vec![EntityRef {
                        schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
                        r#type: "service".to_string(),
                        id_keys: vec!["service.name".to_string()],
                        description_keys: vec!["service.namespace".to_string()],
                    }],
                }),
                scope_spans: vec![
                    ScopeSpans {
                        scope: Some(InstrumentationScope {
                            name: "opentelemetry.rust.test".to_string(),
                            version: "0.31.0".to_string(),
                            attributes: vec![kv_str("scope.tag", "interop")],
                            dropped_attributes_count: 1,
                        }),
                        spans: vec![
                            Span {
                                trace_id: hex_decode("fedcba98765432100123456789abcdef"),
                                span_id: hex_decode("0011223344556677"),
                                trace_state: "vendor=rust-ok".to_string(),
                                parent_span_id: vec![],
                                flags: 257,
                                name: "grpc.ingest".to_string(),
                                kind: 2, // SERVER
                                start_time_unix_nano: 1_710_000_000_000_000_000,
                                end_time_unix_nano: 1_710_000_000_080_000_000,
                                attributes: vec![
                                    kv_str("rpc.system", "grpc"),
                                    kv_str("empty.str", ""),
                                    kv_int("rpc.grpc.status_code", 0),
                                    kv_int("neg.i64", -8_000_000_000_000),
                                    kv_double("payload.ratio", 0.875),
                                    kv_bool("compressed", true),
                                    kv_bool("dry_run", false),
                                    kv_bytes("sig.raw", vec![0xDE, 0xAD, 0xBE, 0xEF]),
                                    KeyValue {
                                        key: "nested.arr".to_string(),
                                        value: Some(AnyValue {
                                            value: Some(AnyVal::ArrayValue(ArrayValue {
                                                values: vec![
                                                    AnyValue {
                                                        value: Some(AnyVal::StringValue(
                                                            "alpha".to_string(),
                                                        )),
                                                    },
                                                    AnyValue {
                                                        value: Some(AnyVal::IntValue(-9)),
                                                    },
                                                    AnyValue {
                                                        value: Some(AnyVal::BytesValue(vec![0x7F])),
                                                    },
                                                ],
                                            })),
                                        }),
                                    },
                                    KeyValue {
                                        key: "nested.kv".to_string(),
                                        value: Some(AnyValue {
                                            value: Some(AnyVal::KvlistValue(KeyValueList {
                                                values: vec![
                                                    kv_str("k1", "v1"),
                                                    kv_int("k2", 77),
                                                ],
                                            })),
                                        }),
                                    },
                                ],
                                dropped_attributes_count: 1,
                                events: vec![Event {
                                    time_unix_nano: 1_710_000_000_030_000_000,
                                    name: "batch.decoded".to_string(),
                                    attributes: vec![kv_int("batch.rows", 2048)],
                                    dropped_attributes_count: 2,
                                }],
                                dropped_events_count: 1,
                                links: vec![Link {
                                    trace_id: hex_decode("101112131415161718191a1b1c1d1e1f"),
                                    span_id: hex_decode("8899aabbccddeeff"),
                                    trace_state: "upstream=1".to_string(),
                                    attributes: vec![kv_str("link.type", "follows_from")],
                                    dropped_attributes_count: 1,
                                    flags: 3,
                                }],
                                dropped_links_count: 2,
                                status: Some(Status {
                                    message: "accepted".to_string(),
                                    code: 1, // OK
                                }),
                            },
                            Span {
                                trace_id: hex_decode("fedcba98765432100123456789abcdef"),
                                span_id: hex_decode("7766554433221100"),
                                trace_state: String::new(),
                                parent_span_id: hex_decode("0011223344556677"),
                                flags: 1,
                                name: "wal.append".to_string(),
                                kind: 1, // INTERNAL
                                start_time_unix_nano: 1_710_000_000_035_000_000,
                                end_time_unix_nano: 1_710_000_000_070_000_000,
                                attributes: vec![kv_int("wal.bytes", 65536)],
                                status: Some(Status {
                                    message: "disk full".to_string(),
                                    code: 2, // ERROR
                                }),
                                ..Default::default()
                            },
                        ],
                        schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
                    },
                    ScopeSpans {
                        scope: Some(InstrumentationScope {
                            name: "opentelemetry.rust.db".to_string(),
                            version: "0.2.0".to_string(),
                            ..Default::default()
                        }),
                        spans: vec![Span {
                            trace_id: hex_decode("fedcba98765432100123456789abcdef"),
                            span_id: hex_decode("1234567890abcdef"),
                            name: "sql.commit".to_string(),
                            kind: 3, // CLIENT
                            start_time_unix_nano: 1_710_000_000_040_000_000,
                            end_time_unix_nano: 1_710_000_000_050_000_000,
                            status: None,
                            ..Default::default()
                        }],
                        schema_url: String::new(),
                    },
                ],
                schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
            },
            ResourceSpans {
                resource: Some(Resource {
                    attributes: vec![kv_str("service.name", "rust-worker")],
                    ..Default::default()
                }),
                scope_spans: vec![ScopeSpans {
                    scope: None,
                    spans: vec![Span {
                        trace_id: hex_decode("aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa"),
                        span_id: hex_decode("bbbbbbbbbbbbbbbb"),
                        name: "job.consume".to_string(),
                        kind: 5, // CONSUMER
                        ..Default::default()
                    }],
                    schema_url: String::new(),
                }],
                schema_url: String::new(),
            },
        ],
    };
    fs::write(dir.join("rust_traces.pb"), trace_req.encode_to_vec())?;
    fs::write(
        dir.join("rust_traces.json"),
        serde_json::to_string_pretty(&trace_req)?,
    )?;

    // 2. Metrics (Protobuf + canonical OTLP/JSON + direct opentelemetry-proto serde JSON)
    let metrics_req = ExportMetricsServiceRequest {
        resource_metrics: vec![ResourceMetrics {
            resource: Some(Resource {
                attributes: vec![
                    kv_str("service.name", "rust-telemetry"),
                    kv_str("cloud.provider", "gcp"),
                ],
                ..Default::default()
            }),
            scope_metrics: vec![ScopeMetrics {
                scope: Some(InstrumentationScope {
                    name: "rust.meter".to_string(),
                    version: "3.0.1".to_string(),
                    ..Default::default()
                }),
                metrics: vec![
                    Metric {
                        name: "memory.usage".to_string(),
                        description: "Heap memory bytes".to_string(),
                        unit: "By".to_string(),
                        metadata: vec![kv_str("owner", "core")],
                        data: Some(MetricData::Gauge(Gauge {
                            data_points: vec![
                                NumberDataPoint {
                                    attributes: vec![kv_str("pool", "arena")],
                                    start_time_unix_nano: 1_710_000_000_000_000_000,
                                    time_unix_nano: 1_710_000_060_000_000_000,
                                    value: Some(NumberVal::AsInt(8_388_608)),
                                    exemplars: vec![
                                        Exemplar {
                                            filtered_attributes: vec![kv_str("alloc", "slab")],
                                            time_unix_nano: 1_710_000_055_000_000_000,
                                            value: Some(ExemplarVal::AsInt(-128)),
                                            span_id: hex_decode("0011223344556677"),
                                            trace_id: hex_decode(
                                                "fedcba98765432100123456789abcdef",
                                            ),
                                        },
                                        Exemplar {
                                            filtered_attributes: vec![],
                                            time_unix_nano: 1_710_000_056_000_000_000,
                                            value: Some(ExemplarVal::AsDouble(42.25)),
                                            span_id: hex_decode("7766554433221100"),
                                            trace_id: hex_decode(
                                                "fedcba98765432100123456789abcdef",
                                            ),
                                        },
                                    ],
                                    flags: 1,
                                },
                                NumberDataPoint {
                                    attributes: vec![kv_str("pool", "cache")],
                                    start_time_unix_nano: 1_710_000_000_000_000_000,
                                    time_unix_nano: 1_710_000_060_000_000_000,
                                    value: Some(NumberVal::AsDouble(4_194_304.5)),
                                    exemplars: vec![],
                                    flags: 0,
                                },
                            ],
                        })),
                    },
                    Metric {
                        name: "rpc.requests".to_string(),
                        description: "Total RPC requests".to_string(),
                        unit: "{req}".to_string(),
                        metadata: vec![],
                        data: Some(MetricData::Sum(Sum {
                            data_points: vec![NumberDataPoint {
                                attributes: vec![kv_str("method", "Query")],
                                start_time_unix_nano: 1_710_000_000_000_000_000,
                                time_unix_nano: 1_710_000_060_000_000_000,
                                value: Some(NumberVal::AsInt(9001)),
                                exemplars: vec![],
                                flags: 0,
                            }],
                            aggregation_temporality: AggregationTemporality::Delta as i32,
                            is_monotonic: true,
                        })),
                    },
                    Metric {
                        name: "query.latency".to_string(),
                        description: "SQL query latency".to_string(),
                        unit: "ms".to_string(),
                        metadata: vec![],
                        data: Some(MetricData::Histogram(Histogram {
                            data_points: vec![
                                HistogramDataPoint {
                                    attributes: vec![kv_str("engine", "otlp")],
                                    start_time_unix_nano: 1_710_000_000_000_000_000,
                                    time_unix_nano: 1_710_000_060_000_000_000,
                                    count: 15,
                                    sum: Some(312.5),
                                    bucket_counts: vec![3, 7, 4, 1],
                                    explicit_bounds: vec![5.0, 25.0, 100.0],
                                    exemplars: vec![Exemplar {
                                        filtered_attributes: vec![kv_str("tenant", "acme")],
                                        time_unix_nano: 1_710_000_055_000_000_000,
                                        value: Some(ExemplarVal::AsDouble(42.25)),
                                        span_id: hex_decode("0011223344556677"),
                                        trace_id: hex_decode("fedcba98765432100123456789abcdef"),
                                    }],
                                    flags: 0,
                                    min: Some(0.5),
                                    max: Some(120.0),
                                },
                                HistogramDataPoint {
                                    attributes: vec![kv_str("engine", "empty")],
                                    start_time_unix_nano: 0,
                                    time_unix_nano: 1_710_000_060_000_000_000,
                                    count: 0,
                                    sum: None,
                                    bucket_counts: vec![],
                                    explicit_bounds: vec![],
                                    exemplars: vec![],
                                    flags: 0,
                                    min: None,
                                    max: None,
                                },
                            ],
                            aggregation_temporality: AggregationTemporality::Cumulative as i32,
                        })),
                    },
                    Metric {
                        name: "rpc.duration.exp".to_string(),
                        description: "Exponential histogram latency".to_string(),
                        unit: "s".to_string(),
                        metadata: vec![],
                        data: Some(MetricData::ExponentialHistogram(ExponentialHistogram {
                            data_points: vec![ExponentialHistogramDataPoint {
                                attributes: vec![kv_str("route", "/query")],
                                start_time_unix_nano: 1_710_000_000_000_000_000,
                                time_unix_nano: 1_710_000_060_000_000_000,
                                count: 20,
                                sum: Some(12.5),
                                scale: -2,
                                zero_count: 3,
                                positive: Some(Buckets {
                                    offset: -1,
                                    bucket_counts: vec![5, 8, 4],
                                }),
                                negative: Some(Buckets {
                                    offset: -4,
                                    bucket_counts: vec![2],
                                }),
                                flags: 0,
                                exemplars: vec![],
                                min: Some(0.01),
                                max: Some(3.5),
                                zero_threshold: 0.001,
                            }],
                            aggregation_temporality: AggregationTemporality::Cumulative as i32,
                        })),
                    },
                    Metric {
                        name: "gc.pause.summary".to_string(),
                        description: "GC pause quantiles".to_string(),
                        unit: "ms".to_string(),
                        metadata: vec![],
                        data: Some(MetricData::Summary(Summary {
                            data_points: vec![SummaryDataPoint {
                                attributes: vec![kv_str("gen", "major")],
                                start_time_unix_nano: 1_710_000_000_000_000_000,
                                time_unix_nano: 1_710_000_060_000_000_000,
                                count: 100,
                                sum: 450.0,
                                quantile_values: vec![
                                    ValueAtQuantile {
                                        quantile: 0.5,
                                        value: 3.2,
                                    },
                                    ValueAtQuantile {
                                        quantile: 0.99,
                                        value: 18.7,
                                    },
                                ],
                                flags: 0,
                            }],
                        })),
                    },
                ],
                schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
            }],
            schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
        }],
    };
    fs::write(dir.join("rust_metrics.pb"), metrics_req.encode_to_vec())?;
    fs::write(
        dir.join("rust_metrics.json"),
        serde_json::to_string_pretty(&CanonicalMetricsReq::from_proto(&metrics_req))?,
    )?;

    // Also emit direct `opentelemetry-proto` serde JSON (Gauge/Sum/Histogram with numeric ints)
    // to prove Crystal decodes opentelemetry-proto's `with-serde` output seamlessly!
    let metrics_serde_subset = ExportMetricsServiceRequest {
        resource_metrics: vec![ResourceMetrics {
            resource: Some(Resource {
                attributes: vec![kv_str("service.name", "rust-serde")],
                ..Default::default()
            }),
            scope_metrics: vec![ScopeMetrics {
                scope: Some(InstrumentationScope {
                    name: "rust.meter".to_string(),
                    version: "0.31.0".to_string(),
                    ..Default::default()
                }),
                metrics: vec![
                    Metric {
                        name: "cpu.ratio".to_string(),
                        unit: "1".to_string(),
                        data: Some(MetricData::Gauge(Gauge {
                            data_points: vec![NumberDataPoint {
                                time_unix_nano: 1_710_000_060_000_000_000,
                                value: Some(NumberVal::AsDouble(0.625)),
                                ..Default::default()
                            }],
                        })),
                        ..Default::default()
                    },
                    Metric {
                        name: "reqs.total".to_string(),
                        unit: "{req}".to_string(),
                        data: Some(MetricData::Sum(Sum {
                            data_points: vec![NumberDataPoint {
                                time_unix_nano: 1_710_000_060_000_000_000,
                                value: Some(NumberVal::AsInt(77)),
                                ..Default::default()
                            }],
                            aggregation_temporality: AggregationTemporality::Cumulative as i32,
                            is_monotonic: true,
                        })),
                        ..Default::default()
                    },
                    Metric {
                        name: "lat.ms".to_string(),
                        unit: "ms".to_string(),
                        data: Some(MetricData::Histogram(Histogram {
                            data_points: vec![HistogramDataPoint {
                                time_unix_nano: 1_710_000_060_000_000_000,
                                count: 4,
                                sum: Some(50.0),
                                bucket_counts: vec![1, 2, 1],
                                explicit_bounds: vec![10.0, 25.0],
                                min: Some(2.0),
                                max: Some(30.0),
                                ..Default::default()
                            }],
                            aggregation_temporality: AggregationTemporality::Delta as i32,
                        })),
                        ..Default::default()
                    },
                ],
                schema_url: String::new(),
            }],
            schema_url: String::new(),
        }],
    };
    fs::write(
        dir.join("rust_metrics_serde.json"),
        serde_json::to_string_pretty(&metrics_serde_subset)?,
    )?;

    // 3. Logs (Protobuf + direct opentelemetry-proto serde JSON)
    let logs_req = ExportLogsServiceRequest {
        resource_logs: vec![ResourceLogs {
            resource: Some(Resource {
                attributes: vec![
                    kv_str("service.name", "rust-scheduler"),
                    kv_str("k8s.pod.name", "sched-0"),
                ],
                ..Default::default()
            }),
            scope_logs: vec![ScopeLogs {
                scope: Some(InstrumentationScope {
                    name: "rust.log.bridge".to_string(),
                    version: "1.4.2".to_string(),
                    ..Default::default()
                }),
                log_records: vec![
                    LogRecord {
                        time_unix_nano: 1_710_000_100_000_000_000,
                        observed_time_unix_nano: 1_710_000_100_001_000_000,
                        severity_number: 13, // WARN
                        severity_text: "WARN".to_string(),
                        body: Some(AnyValue {
                            value: Some(AnyVal::StringValue(
                                "compaction queue depth high".to_string(),
                            )),
                        }),
                        attributes: vec![
                            kv_int("queue.depth", 512),
                            kv_str("shard", "s-04"),
                            kv_bytes("digest", vec![0xAA, 0xBB]),
                        ],
                        dropped_attributes_count: 2,
                        flags: 1,
                        trace_id: hex_decode("fedcba98765432100123456789abcdef"),
                        span_id: hex_decode("0011223344556677"),
                        event_name: "compaction.backpressure".to_string(),
                    },
                    LogRecord {
                        time_unix_nano: 1_710_000_200_000_000_000,
                        observed_time_unix_nano: 1_710_000_200_000_250_000,
                        severity_number: 10, // INFO2
                        severity_text: "INFO2".to_string(),
                        body: Some(AnyValue {
                            value: Some(AnyVal::KvlistValue(KeyValueList {
                                values: vec![
                                    kv_str("phase", "flush"),
                                    kv_int("segments", 7),
                                    KeyValue {
                                        key: "tags".to_string(),
                                        value: Some(AnyValue {
                                            value: Some(AnyVal::ArrayValue(ArrayValue {
                                                values: vec![
                                                    AnyValue {
                                                        value: Some(AnyVal::StringValue(
                                                            "fast".to_string(),
                                                        )),
                                                    },
                                                    AnyValue {
                                                        value: Some(AnyVal::IntValue(3)),
                                                    },
                                                ],
                                            })),
                                        }),
                                    },
                                ],
                            })),
                        }),
                        attributes: vec![kv_bool("async", true)],
                        ..Default::default()
                    },
                    LogRecord {
                        time_unix_nano: 1_710_000_300_000_000_000,
                        severity_number: 21, // FATAL
                        body: None,
                        ..Default::default()
                    },
                ],
                schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
            }],
            schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
        }],
    };
    fs::write(dir.join("rust_logs.pb"), logs_req.encode_to_vec())?;
    fs::write(
        dir.join("rust_logs.json"),
        serde_json::to_string_pretty(&logs_req)?,
    )?;

    // 4. Profiles (Protobuf v0.31 via opentelemetry-proto profiles::v1development!)
    let profiles_req = ExportProfilesServiceRequest {
        resource_profiles: vec![ResourceProfiles {
            resource: Some(Resource {
                attributes: vec![kv_str("service.name", "rust-profiler")],
                ..Default::default()
            }),
            scope_profiles: vec![ScopeProfiles {
                scope: Some(InstrumentationScope {
                    name: "rust.ebpf".to_string(),
                    version: "0.31.0".to_string(),
                    ..Default::default()
                }),
                profiles: vec![Profile {
                    sample_type: Some(ProfileValueType {
                        type_strindex: 1,
                        unit_strindex: 2,
                        aggregation_temporality: ProfileTemporality::Delta as i32,
                    }),
                    sample: vec![ProfileSample {
                        stack_index: 1,
                        values: vec![15_000_000, 3],
                        attribute_indices: vec![1],
                        link_index: 1,
                        timestamps_unix_nano: vec![1_710_000_500_000_000_000],
                    }],
                    time_unix_nano: 1_710_000_500_000_000_000,
                    duration_nano: 5_000_000_000,
                    period_type: Some(ProfileValueType {
                        type_strindex: 1,
                        unit_strindex: 2,
                        aggregation_temporality: ProfileTemporality::Unspecified as i32,
                    }),
                    period: 1_000_000,
                    comment_strindices: vec![8], // exercises v0.31 tag 7!
                    profile_id: hex_decode("aabbccddeeff00112233445566778899"),
                    dropped_attributes_count: 2,
                    original_payload_format: "jfr".to_string(),
                    original_payload: vec![0x46, 0x4C, 0x52, 0x00],
                    attribute_indices: vec![1],
                }],
                schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
            }],
            schema_url: "https://opentelemetry.io/schemas/1.28.0".to_string(),
        }],
        dictionary: Some(ProfilesDictionary {
            mapping_table: vec![
                ProfileMapping::default(),
                ProfileMapping {
                    memory_start: 0x4000,
                    memory_limit: 0x8000,
                    file_offset: 0x200,
                    filename_strindex: 6,
                    attribute_indices: vec![1],
                },
            ],
            location_table: vec![
                ProfileLocation::default(),
                ProfileLocation {
                    mapping_index: 1,
                    address: 0x4120,
                    line: vec![ProfileLine {
                        function_index: 1,
                        line: 88,
                        column: 12,
                    }],
                    attribute_indices: vec![1],
                },
                ProfileLocation {
                    mapping_index: 1,
                    address: 0x4500,
                    line: vec![ProfileLine {
                        function_index: 2,
                        line: 210,
                        column: 4,
                    }],
                    attribute_indices: vec![],
                },
            ],
            function_table: vec![
                ProfileFunction::default(),
                ProfileFunction {
                    name_strindex: 3,
                    system_name_strindex: 3,
                    filename_strindex: 5,
                    start_line: 80,
                },
                ProfileFunction {
                    name_strindex: 4,
                    system_name_strindex: 4,
                    filename_strindex: 5,
                    start_line: 200,
                },
            ],
            link_table: vec![
                ProfileLink::default(),
                ProfileLink {
                    trace_id: hex_decode("fedcba98765432100123456789abcdef"),
                    span_id: hex_decode("0011223344556677"),
                },
            ],
            string_table: vec![
                "".to_string(),
                "cpu".to_string(),
                "nanoseconds".to_string(),
                "parse_sql".to_string(),
                "exec_plan".to_string(),
                "engine.rs".to_string(),
                "/usr/local/bin/server".to_string(),
                "thread.name".to_string(),
                "sampled via perf_event".to_string(),
                "ns".to_string(),
            ],
            attribute_table: vec![
                KeyValueAndUnit::default(),
                KeyValueAndUnit {
                    key_strindex: 7,
                    value: Some(AnyValue {
                        value: Some(AnyVal::StringValue("tokio-worker-0".to_string())),
                    }),
                    unit_strindex: 9,
                },
            ],
            stack_table: vec![
                ProfileStack::default(),
                ProfileStack {
                    location_indices: vec![1, 2],
                },
            ],
        }),
    };
    fs::write(dir.join("rust_profiles.pb"), profiles_req.encode_to_vec())?;

    // 5. Export Responses (Protobuf + opentelemetry-proto serde JSON + canonical JSON)
    let tr_ok = ExportTraceServiceResponse {
        partial_success: None,
    };
    let tr_ps = ExportTraceServiceResponse {
        partial_success: Some(ExportTracePartialSuccess {
            rejected_spans: 11,
            error_message: "bad trace_id".to_string(),
        }),
    };
    let mr_ps = ExportMetricsServiceResponse {
        partial_success: Some(ExportMetricsPartialSuccess {
            rejected_data_points: 22,
            error_message: "nan bound".to_string(),
        }),
    };
    let lr_ps = ExportLogsServiceResponse {
        partial_success: Some(ExportLogsPartialSuccess {
            rejected_log_records: 33,
            error_message: "oversized body".to_string(),
        }),
    };
    let pr_ps = ExportProfilesServiceResponse {
        partial_success: Some(ExportProfilesPartialSuccess {
            rejected_profiles: 44,
            error_message: "invalid stack_index".to_string(),
        }),
    };

    fs::write(dir.join("rust_resp_traces_ok.pb"), tr_ok.encode_to_vec())?;
    fs::write(
        dir.join("rust_resp_traces_ok.json"),
        serde_json::to_string(&tr_ok)?,
    )?;
    fs::write(dir.join("rust_resp_traces_partial.pb"), tr_ps.encode_to_vec())?;
    fs::write(
        dir.join("rust_resp_traces_partial.json"),
        serde_json::to_string(&tr_ps)?,
    )?;
    fs::write(dir.join("rust_resp_metrics_partial.pb"), mr_ps.encode_to_vec())?;
    fs::write(
        dir.join("rust_resp_metrics_partial.json"),
        serde_json::to_string(&mr_ps)?,
    )?;
    fs::write(dir.join("rust_resp_logs_partial.pb"), lr_ps.encode_to_vec())?;
    fs::write(
        dir.join("rust_resp_logs_partial.json"),
        serde_json::to_string(&lr_ps)?,
    )?;
    fs::write(dir.join("rust_resp_profiles_partial.pb"), pr_ps.encode_to_vec())?;
    fs::write(
        dir.join("rust_resp_profiles_partial.json"),
        serde_json::to_string(&pr_ps)?,
    )?;

    // 6. google.rpc.Status (Protobuf + Proto3 JSON)
    let rpc_status = GoogleRpcStatus {
        code: 14, // UNAVAILABLE
        message: "collector overloaded".to_string(),
        details: vec![prost_types::Any {
            type_url: "type.googleapis.com/google.rpc.RetryInfo".to_string(),
            value: vec![0x0A, 0x02, 0x08, 0x1E],
        }],
    };
    fs::write(dir.join("rust_rpc_status.pb"), rpc_status.encode_to_vec())?;
    fs::write(
        dir.join("rust_rpc_status.json"),
        serde_json::to_string_pretty(&JsonRpcStatus::from_proto(&rpc_status))?,
    )?;

    let report = json!({
        "command": "generate-rust",
        "status": "ok",
    });
    println!("{}", serde_json::to_string_pretty(&report)?);
    Ok(())
}

fn main() -> Result<()> {
    let args: Vec<String> = env::args().collect();
    if args.len() < 3 {
        bail!("usage: otlp_interop_rs <verify-crystal|generate-rust> <dir>");
    }
    let dir = Path::new(&args[2]);
    match args[1].as_str() {
        "verify-crystal" => verify_crystal(dir),
        "generate-rust" => generate_rust(dir),
        other => bail!("unknown subcommand: {other}"),
    }
}

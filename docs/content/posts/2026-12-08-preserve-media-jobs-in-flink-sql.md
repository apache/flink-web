---
title: "Preserve media jobs with no video candidates in Flink SQL"
date: "2026-12-08T08:00:00.000Z"
slug: "preserve-media-jobs-in-flink-sql"
url: "/2026/12/08/preserve-media-jobs-in-flink-sql/"
authors:
- Mr-ZhangBo:
  name: "Zhang Bo"
---

A media review queue can receive a video with several renditions, an image-only result, or a result that contains audio only. If the queue derives its work list by expanding the video array with a cross join, the last two inputs disappear. That can make a review dashboard report that a job was never received.

This example compares a left join over `UNNEST` with a cross join in bounded Flink SQL. The input is a synthetic snapshot per job. Each video candidate has a short, non-null display label. The audio count is known before the video array is expanded.

## Run the fixture

Save the following as `media-candidates.sql` and run it with the Flink 1.20.6 SQL Client. It uses inline values and reads no remote media.

```sql
SET 'execution.target' = 'local';
SET 'execution.runtime-mode' = 'batch';
SET 'sql-client.execution.result-mode' = 'tableau';
SET 'parallelism.default' = '1';

CREATE TEMPORARY VIEW media_snapshots AS
SELECT job_id, platform, video_variants, audio_count
FROM (
  VALUES
    (101, 'tiktok', ARRAY['360p', '720p'], 1),
    (102, 'instagram', ARRAY_REMOVE(ARRAY['fixture'], 'fixture'), 0),
    (103, 'tiktok', CAST(NULL AS ARRAY<STRING>), 1),
    (104, 'instagram', ARRAY['unknown'], 0)
) AS fixtures(job_id, platform, video_variants, audio_count);

-- LEFT JOIN preserves the snapshot when its array is empty or missing.
SELECT
  s.job_id,
  s.platform,
  COUNT(v.quality) AS video_count,
  COUNT(*) AS expanded_rows,
  s.audio_count
FROM media_snapshots AS s
LEFT JOIN UNNEST(s.video_variants) AS v(quality) ON TRUE
GROUP BY s.job_id, s.platform, s.audio_count
ORDER BY s.job_id;

-- Cross join baseline: only inputs with an actual element survive.
SELECT
  s.job_id,
  COUNT(v.quality) AS video_count
FROM media_snapshots AS s
CROSS JOIN UNNEST(s.video_variants) AS v(quality)
GROUP BY s.job_id
ORDER BY s.job_id;
```

If you use Docker, run this from the directory containing the SQL file.

```bash
docker run --rm --network none --hostname localhost \
  --mount type=bind,source="$PWD/media-candidates.sql",target=/example.sql,readonly \
  --entrypoint /opt/flink/bin/sql-client.sh \
  flink:1.20.6-scala_2.12-java17 -f /example.sql
```

## Read the two results

The left join should keep all four input jobs.

| job_id | platform | video_count | expanded_rows | audio_count |
| --- | --- | --- | --- | --- |
| 101 | tiktok | 2 | 2 | 1 |
| 102 | instagram | 0 | 1 | 0 |
| 103 | tiktok | 0 | 1 | 1 |
| 104 | instagram | 1 | 1 | 0 |

For jobs 102 and 103, Flink preserves the original row and the right-side quality field is NULL. `COUNT(*)` includes that placeholder. `COUNT(v.quality)` counts only actual video candidates because the adapter gives every candidate a non-null label. The cross join result contains jobs 101 and 104 only.

Job 104 has a video even though its quality label is unknown. Use the literal label `unknown` for that case. Reserve a NULL array for a missing video field if you need to distinguish missing input from an explicitly empty list. Keep a separate field for that distinction when you group the output. A filter on the right-hand field in a subsequent WHERE clause can remove the placeholder rows and undo the preservation step.

## Adapt the fixture to an API

My example uses the normalized candidate shape of EasyDown, which I maintain. Its [API documentation](https://easydown.org/docs/en/api) describes the platform endpoints and the shared media response. Map the media response to one row per review job before running the query. Keep authenticated requests on the service side and pass short metadata labels to Flink. The fixture has no access tokens or playback URLs.

I ran both queries in the Flink 1.20.6 SQL Client with networking disabled. The left join returned four rows and the cross join returned two. The example uses batch mode over a fixed snapshot. A streaming deployment has different state, update, and sink requirements. AI helped draft the explanation.

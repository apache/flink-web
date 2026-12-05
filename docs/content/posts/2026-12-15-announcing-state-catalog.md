---
title:  "Introducing the State Catalog: Explore Flink Checkpoints and Savepoints on S3 with SQL"
date: "2026-12-15T08:00:00.000Z"
slug: "announcing-state-catalog"
url: "/2026/12/15/announcing-state-catalog/"
authors:
- gyfora:
  name: "Gyula Fora"
- gaborgsomogyi:
  name: "Gabor Somogyi"
aliases:
- /news/2026/12/15/announcing-state-catalog.html
---

Checkpoints and savepoints hold the state of your Flink applications, but getting a look at it has always taken more effort than it should. When they live in an S3 bucket, looking inside has meant writing a State Processor API program, or hand-writing a `CREATE TABLE` for every operator with its exact UID, state names and types.

Apache Flink 2.4 brings state much closer to its users. The new **state catalog** exposes the checkpoints and savepoints in your bucket as ordinary Flink SQL databases and tables. Register it with a single `CREATE CATALOG` statement and query your state with the SQL you already know: no DDL to write, no job code to ship. Looking at your state should be as simple as running a query.

What you get:

- **Auto-registration:** new checkpoints and savepoints show up as databases with tables on their own
- **Schema inference:** tables and columns come from the snapshot itself, no DDL to write
- **Predicate pushdown:** key lookups stay fast, even at terabyte scale
- **Backward compatibility:** snapshots written by older Flink versions can be queried too

## How it works

<div style="text-align: center; margin: 20px 0;">
  <img src="/img/blog/2026-12-15-announcing-state-catalog/state-catalog-architecture.png" alt="State catalog overview: a Flink job writes a checkpoint to a file system. The state catalog in Flink SQL observes it and registers every checkpoint and savepoint as a database with tables, which you query with plain SQL. The advantages: snapshots register themselves, schemas are inferred so no DDL is needed, predicate pushdown keeps key lookups fast at terabyte scale, and snapshots written by older Flink versions stay readable." style="max-width: 100%; height: auto;" />
</div>

Your jobs keep writing checkpoints and savepoints to your file system exactly as before. The state catalog scans the directories you configure and registers every snapshot (a checkpoint or a savepoint) as a database, and the state of its operators as tables. It reads the snapshot files directly, so there is no export step. Queries are regular Flink SQL.

## Supported state types

<style>
  .markdown table.table.state-types { display: table; width: 100%; margin: 20px 0; }
  .markdown table.table.state-types th,
  .markdown table.table.state-types td { padding: 10px 16px; border: 1px solid rgba(128, 128, 128, 0.5); text-align: left; vertical-align: middle; }
  .markdown table.table.state-types thead tr { background: #17202C; color: #ffffff; }
  .markdown table.table.state-types thead th { color: #ffffff; border-color: #3B4656; }
  .markdown table.table.state-types th:first-child,
  .markdown table.table.state-types td:first-child { width: 26%; }
  .markdown table.table.state-types .supported { text-align: center; width: 140px; }
  .markdown table.table.state-types td.supported { font-size: 1.3em; }
  .markdown table.table.state-types tbody tr:nth-child(even) { background: rgba(128, 128, 128, 0.1); }
</style>

<table class="table state-types">
  <thead>
    <tr><th>State type</th><th>Flink state</th><th class="supported">Supported</th></tr>
  </thead>
  <tbody>
    <tr><td><strong>Keyed state</strong></td><td><code>ValueState</code>, <code>ListState</code>, <code>MapState</code></td><td class="supported">✅</td></tr>
    <tr><td><strong>Window state</strong></td><td>State of windowed operators</td><td class="supported">✅</td></tr>
    <tr><td><strong>Operator state</strong></td><td><code>ListState</code>, union <code>ListState</code></td><td class="supported">✅</td></tr>
    <tr><td><strong>Broadcast state</strong></td><td><code>BroadcastState</code></td><td class="supported">✅</td></tr>
  </tbody>
</table>

The [documentation](https://nightlies.apache.org/flink/flink-docs-release-2.4/docs/libs/state_processor_api/#state-catalog) has the details for each of them.

## What you can do with it

State is most valuable when something looks odd, or before it does:

- **Inspect.** What does my application currently believe about this customer?
- **Validate.** Did last night's upgrade change my state the way I expected? Compare the snapshots from before and after.
- **Debug.** Which key is out of line? Rank keys by the number of elements in a list state, then look at the keys that stand out.
- **Prevent.** Catch problems before they page anyone. Every new checkpoint registers itself, so the same check can run against each one.

The same queries can be just as useful in tests, incident response and postmortems.

## Try it in three steps

We assume that your platform already provides the state catalog (part of `flink-state-processor-api`) and the S3 file system (`flink-s3-fs-native`), so you can go straight to the SQL.

**1. Register the catalog.** Every `directory.<label>` option adds a location to scan, and the label becomes the first part of the database names:

```sql
-- snapshots are bounded data, so batch mode fits
SET 'execution.runtime-mode' = 'batch';

-- the module is needed for the `metadata` view
LOAD MODULE state;

CREATE CATALOG state WITH (
  'type' = 'state',
  'directory.checkpoints' = 's3://my-bucket/flink/my-app/checkpoints',
  'directory.savepoints'  = 's3://my-bucket/flink/my-app/savepoints'
);

USE CATALOG state;
```

**2. Browse.** Every snapshot becomes a database, named `<label>/<creation time>/<path>`. These names contain characters such as `/` and `:`, so quote them with backticks. Inside a snapshot, the state of its operators is exposed as tables:

```sql
SHOW DATABASES;
-- +--------------------------------------------------------------------------+
-- |                                                            database name |
-- +--------------------------------------------------------------------------+
-- | checkpoints/2026-12-02T11:03:33Z/c9ea1fef38484ad9c8fa25067162f7cb/chk-19 |
-- |            savepoints/2026-12-02T11:03:36Z/savepoint-c9ea1f-a742f4fbe20f |
-- +--------------------------------------------------------------------------+

USE `savepoints/2026-12-02T11:03:36Z/savepoint-c9ea1f-a742f4fbe20f`;

SHOW TABLES;
-- +-----------------------------------+
-- |                        table name |
-- +-----------------------------------+
-- |                          metadata |
-- |                  uid_orders_keyed |
-- | uid_orders_open_orders_keyed_flat |
-- +-----------------------------------+
```

**3. Ask questions.** In this example the job's keyed operator was defined with `.uid("orders")`, so its state is in `uid_orders_keyed`. Each state of the operator is a column, a POJO becomes a `ROW`, and the key is `state_key`:

```sql
-- Which operators are in this savepoint, and how big is their state?
SELECT `operator-name`, `operator-uid`, `operator-total-size-in-bytes` FROM metadata;
-- +-------------------------+--------------+------------------------------+
-- |           operator-name | operator-uid | operator-total-size-in-bytes |
-- +-------------------------+--------------+------------------------------+
-- | Source: Sequence Source |       <NULL> |                          546 |
-- |            Sink: Writer |      discard |                            0 |
-- |                     Map |       <NULL> |                            0 |
-- |            KeyedProcess |       orders |                       350623 |
-- +-------------------------+--------------+------------------------------+

-- One customer's state
SELECT state_key, order_count, total_spend, profile
FROM uid_orders_keyed WHERE state_key = 42;
-- +-----------+-------------+-------------+-------------+
-- | state_key | order_count | total_spend |     profile |
-- +-----------+-------------+-------------+-------------+
-- |        42 |          34 |      1675.0 | (HU, basic) |
-- +-----------+-------------+-------------+-------------+

-- Which customer holds the most open orders?
SELECT state_key, CARDINALITY(open_orders) AS open_order_count
FROM uid_orders_keyed ORDER BY open_order_count DESC, state_key LIMIT 3;
-- +-----------+------------------+
-- | state_key | open_order_count |
-- +-----------+------------------+
-- |         7 |             6728 |
-- |         1 |               34 |
-- |         2 |               34 |
-- +-----------+------------------+
```

Customer 7 holds 6,728 open orders, while every other customer holds 34 or fewer. That took one query: no job, no DDL, no extra classes.

## Availability

The state catalog is available in Apache Flink 2.4 as part of the `flink-state-processor-api` module, and works on any file system Flink supports; S3 is where we started. Its API is marked `@PublicEvolving`, so expect it to grow, and tell us what you would like to see next.

## Get involved

- **Documentation:** [State Catalog](https://nightlies.apache.org/flink/flink-docs-release-2.4/docs/libs/state_processor_api/#state-catalog)
- **Mailing lists:** subscribe to `user@flink.apache.org` (usage questions) or `dev@flink.apache.org` (development discussion) via [flink.apache.org/community.html](https://flink.apache.org/community.html)
- **Bug reports and feature requests:** [JIRA (FLINK project)](https://issues.apache.org/jira/browse/FLINK)

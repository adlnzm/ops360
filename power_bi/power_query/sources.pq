// Power Query (M) — one query per view. Replace server/database. Windows auth assumed.
let
    Source = Sql.Database(".\SQLEXPRESS", "ServiceOps360_Rebuild"),
    FactCaseSLA = Source{[Schema = "rpt", Item = "vw_CaseSLADetail"]}[Data],
    Typed = Table.TransformColumnTypes(FactCaseSLA, {{"CreatedAt", type datetime}, {"FirstResponseDueAt", type datetime}, {"ResolutionDueAt", type datetime}})
in
    Typed
// All timestamps are UTC. Add a Qatar-local column here (DateTime.AddZone / +3h) for display only.

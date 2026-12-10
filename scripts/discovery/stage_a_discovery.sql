-- STAGE A DISCOVERY (READ-ONLY). Run against your EXISTING ServiceOps360 database to produce the audit inputs.
SELECT @@VERSION AS sql_version;
SELECT name, compatibility_level, collation_name FROM sys.databases WHERE name = DB_NAME();
SELECT s.name AS schema_name, o.type_desc, COUNT(*) AS object_count FROM sys.objects o JOIN sys.schemas s ON s.schema_id=o.schema_id WHERE o.is_ms_shipped=0 GROUP BY s.name, o.type_desc ORDER BY 1,2;
SELECT s.name AS schema_name, t.name AS table_name, c.column_id, c.name AS column_name, ty.name AS data_type, c.max_length, c.precision, c.scale, c.is_nullable
FROM sys.tables t JOIN sys.schemas s ON s.schema_id=t.schema_id JOIN sys.columns c ON c.object_id=t.object_id JOIN sys.types ty ON ty.user_type_id=c.user_type_id ORDER BY 1,2,3;
SELECT 'FK' AS kind, fk.name, OBJECT_SCHEMA_NAME(fk.parent_object_id)+'.'+OBJECT_NAME(fk.parent_object_id) AS on_table, OBJECT_SCHEMA_NAME(fk.referenced_object_id)+'.'+OBJECT_NAME(fk.referenced_object_id) AS detail FROM sys.foreign_keys fk
UNION ALL SELECT 'CHECK', cc.name, OBJECT_SCHEMA_NAME(cc.parent_object_id)+'.'+OBJECT_NAME(cc.parent_object_id), cc.definition FROM sys.check_constraints cc
UNION ALL SELECT 'KEY', kc.name, OBJECT_SCHEMA_NAME(kc.parent_object_id)+'.'+OBJECT_NAME(kc.parent_object_id), kc.type_desc FROM sys.key_constraints kc;
SELECT OBJECT_SCHEMA_NAME(i.object_id) AS schema_name, OBJECT_NAME(i.object_id) AS table_name, i.name AS index_name, i.type_desc, i.is_unique, i.has_filter, i.filter_definition FROM sys.indexes i WHERE OBJECTPROPERTY(i.object_id,'IsUserTable')=1 AND i.name IS NOT NULL ORDER BY 1,2,3;
SELECT OBJECT_SCHEMA_NAME(parent_id)+'.'+OBJECT_NAME(parent_id) AS on_table, name, is_disabled FROM sys.triggers WHERE is_ms_shipped=0;
SELECT OBJECT_SCHEMA_NAME(m.object_id) AS schema_name, OBJECT_NAME(m.object_id) AS object_name, o.type_desc, o.modify_date, m.definition FROM sys.sql_modules m JOIN sys.objects o ON o.object_id=m.object_id WHERE o.is_ms_shipped=0 ORDER BY 1,2;
SELECT s.name AS schema_name, t.name AS table_name, SUM(p.rows) AS row_count FROM sys.tables t JOIN sys.schemas s ON s.schema_id=t.schema_id JOIN sys.partitions p ON p.object_id=t.object_id AND p.index_id IN (0,1) GROUP BY s.name, t.name ORDER BY 1,2;

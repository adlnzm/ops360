-- Creates a NEW, separate database. It never touches an existing ServiceOps360 database.
-- Minimum supported: SQL Server 2016 SP1 (CREATE OR ALTER, THROW, JSON). Verify with SELECT @@VERSION.
IF DB_ID(N'ServiceOps360_Rebuild') IS NULL CREATE DATABASE ServiceOps360_Rebuild;
GO

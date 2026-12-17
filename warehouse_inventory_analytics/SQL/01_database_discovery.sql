USE WideWorldImporters;
GO

-- Daftar tabel dan jumlah baris
SELECT s.name AS skema, t.name AS tabel, SUM(p.rows) AS jumlah_baris
FROM sys.tables t
JOIN sys.schemas s ON s.schema_id = t.schema_id
JOIN sys.partitions p ON p.object_id = t.object_id AND p.index_id IN (0,1)
GROUP BY s.name, t.name
ORDER BY jumlah_baris DESC;

-- Rentang tanggal dan volume order
SELECT MIN(OrderDate) AS awal, MAX(OrderDate) AS akhir, COUNT(*) AS jumlah_order
FROM Sales.Orders;



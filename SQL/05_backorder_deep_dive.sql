/* =====================================================================
   05_backorder_deep_dive.sql
   Menguji dua kelemahan interpretasi dari hasil 04_root_cause.sql:
     (a) Backorder 100% "terlambat" bisa jadi artefak definisi, karena
         tanggal janji kirim mungkin diwarisi dari order asal.  -> F7
     (b) Tingkat "tidak pernah ditagih" per tahun bias oleh data yang
         berhenti di 2016-05-31 (backorder baru belum sempat dipenuhi).
         Perbandingan yang adil memakai kohort dengan jendela waktu
         yang sama.                                              -> F8a, F8b
   Plus: status stok produk di balik backorder (F9) dan konfirmasi
   distribusi profit pelanggan (F10).
   Prasyarat: 01_reporting_views.sql sudah dijalankan.
   Jalankan per query agar semua baris hasil terlihat.
   ===================================================================== */
USE WideWorldImporters;
GO

-- F7. Apakah backorder mewarisi tanggal janji kirim dari order asalnya?
--     (Arah relasi: order asal -> BackorderOrderID -> order backorder)
SELECT COUNT(*) AS OriginalBackorderPairs,
       SUM(CASE WHEN b.ExpectedDeliveryDate = o.ExpectedDeliveryDate THEN 1 ELSE 0 END) AS SameExpectedDate,
       SUM(CASE WHEN b.OrderDate = o.OrderDate THEN 1 ELSE 0 END)                       AS SameOrderDate,
       AVG(DATEDIFF(DAY, o.ExpectedDeliveryDate, b.ExpectedDeliveryDate) * 1.0)       AS AvgExpectedShiftDays
FROM Sales.Orders o
JOIN Sales.Orders b ON b.OrderID = o.BackorderOrderID;

-- F8a. Berapa lama backorder dipenuhi? (semua kohort digabung)
WITH b AS (
    SELECT o.OrderID, o.OrderDate,
           DATEDIFF(DAY, o.OrderDate, i.InvoiceDate) AS DaysToInvoice
    FROM Sales.Orders o
    LEFT JOIN Sales.Invoices i ON i.OrderID = o.OrderID
    WHERE EXISTS (SELECT 1 FROM Sales.Orders x WHERE x.BackorderOrderID = o.OrderID)
),
bk AS (
    SELECT *,
           CASE WHEN DaysToInvoice IS NULL THEN '6. Not invoiced by data end'
                WHEN DaysToInvoice <= 7    THEN '1. 0-7 days'
                WHEN DaysToInvoice <= 30   THEN '2. 8-30 days'
                WHEN DaysToInvoice <= 90   THEN '3. 31-90 days'
                WHEN DaysToInvoice <= 365  THEN '4. 91-365 days'
                ELSE                            '5. Over 365 days'
           END AS TimeToFulfil
    FROM b
)
SELECT TimeToFulfil,
       COUNT(*) AS Backorders,
       COUNT(*) * 1.0 / SUM(COUNT(*)) OVER () AS Pct
FROM bk
GROUP BY TimeToFulfil
ORDER BY TimeToFulfil;

-- F8b. Perbandingan adil antar kohort: % backorder dipenuhi dalam 90 hari.
--      Hanya kohort yang punya jendela observasi penuh 90 hari sebelum data berakhir.
DECLARE @maxdate date = (SELECT MAX(OrderDate) FROM Sales.Orders);

WITH b AS (
    SELECT o.OrderID, o.OrderDate,
           DATEDIFF(DAY, o.OrderDate, i.InvoiceDate) AS DaysToInvoice
    FROM Sales.Orders o
    LEFT JOIN Sales.Invoices i ON i.OrderID = o.OrderID
    WHERE EXISTS (SELECT 1 FROM Sales.Orders x WHERE x.BackorderOrderID = o.OrderID)
)
SELECT YEAR(OrderDate) AS CohortYear,
       COUNT(*)        AS Backorders,
       SUM(CASE WHEN DaysToInvoice <= 90 THEN 1 ELSE 0 END)              AS Fulfilled90d,
       SUM(CASE WHEN DaysToInvoice <= 90 THEN 1 ELSE 0 END) * 1.0 / COUNT(*) AS Fulfilled90dRate
FROM b
WHERE OrderDate <= DATEADD(DAY, -90, @maxdate)
GROUP BY YEAR(OrderDate)
ORDER BY CohortYear;
GO

-- F9. Status stok produk di balik order yang belum ditagih (indikasi stockout)
WITH u AS (
    SELECT ol.StockItemID,
           COUNT(DISTINCT o.OrderID)       AS UnfulfilledOrders,
           SUM(ol.Quantity * ol.UnitPrice) AS PotentialRevenueExTax
    FROM Sales.Orders o
    JOIN Sales.OrderLines ol ON ol.OrderID = o.OrderID
    WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID)
    GROUP BY ol.StockItemID
)
SELECT TOP 15 si.StockItemName,
       u.UnfulfilledOrders,
       u.PotentialRevenueExTax,
       h.QuantityOnHand,
       h.ReorderLevel,
       h.TargetStockLevel,
       si.LeadTimeDays,
       (SELECT MAX(pol.LastReceiptDate)
          FROM Purchasing.PurchaseOrderLines pol
         WHERE pol.StockItemID = u.StockItemID) AS LastPurchaseReceipt
FROM u
JOIN Warehouse.StockItems si        ON si.StockItemID = u.StockItemID
JOIN Warehouse.StockItemHoldings h  ON h.StockItemID  = u.StockItemID
ORDER BY u.PotentialRevenueExTax DESC;

-- F10. Konfirmasi Pareto: share profit per desil pelanggan (desil 1 = 10% pelanggan teratas)
WITH c AS (
    SELECT CustomerID, SUM(LineProfit) AS Profit
    FROM reporting.vw_sales_lines
    GROUP BY CustomerID
),
d AS (
    SELECT *, NTILE(10) OVER (ORDER BY Profit DESC) AS Decile
    FROM c
)
SELECT Decile,
       COUNT(*)    AS Customers,
       SUM(Profit) AS Profit,
       SUM(Profit) * 1.0 / SUM(SUM(Profit)) OVER () AS ProfitShare
FROM d
GROUP BY Decile
ORDER BY Decile;
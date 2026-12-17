/* =====================================================================
   03_followup_investigations.sql
   Penyelidikan lanjutan dari hasil 00_profiling.sql.
   Prasyarat: 01_reporting_views.sql sudah dijalankan.
   Tiga temuan yang diselidiki:
     F1. 3.085 order tidak punya invoice (4,2%)
     F2. Sebaran keterlambatan pengiriman (hasil P6 tidak terlihat utuh)
     F3. 4.626 invoice line dengan profit negatif (2,0% dari seluruh baris)
   ===================================================================== */
USE WideWorldImporters;
GO

/* ---------------- F1. Order tanpa invoice ---------------- */

-- F1a. Tingkat order tanpa invoice per tahun (angka absolut saja menyesatkan karena volume order naik)
SELECT YEAR(OrderDate) AS OrderYear,
       COUNT(*) AS Orders,
       SUM(CASE WHEN InvoiceID IS NULL THEN 1 ELSE 0 END) AS NoInvoice,
       SUM(CASE WHEN InvoiceID IS NULL THEN 1 ELSE 0 END) * 1.0 / COUNT(*) AS NoInvoiceRate
FROM reporting.vw_order_fulfillment
GROUP BY YEAR(OrderDate)
ORDER BY OrderYear;

-- F1b. Karakteristik order tanpa invoice vs yang punya invoice
-- Flag subquery dihitung dulu di CTE, karena SQL Server tidak mengizinkan
-- fungsi agregat membungkus subquery (Msg 130).
WITH f AS (
    SELECT v.*,
           CASE WHEN EXISTS (SELECT 1 FROM Sales.Orders b WHERE b.BackorderOrderID = v.OrderID)
                THEN 1 ELSE 0 END AS ReferencedAsBackorderFlag
    FROM reporting.vw_order_fulfillment v
)
SELECT CASE WHEN InvoiceID IS NULL THEN 'No invoice' ELSE 'Invoiced' END AS InvoiceState,
       COUNT(*) AS Orders,
       SUM(CASE WHEN BackorderOrderID IS NOT NULL THEN 1 ELSE 0 END) AS HasBackorderLink,
       SUM(ReferencedAsBackorderFlag)                                AS ReferencedAsBackorder,
       SUM(CASE WHEN PickedQty = 0 THEN 1 ELSE 0 END)                AS NothingPicked,
       SUM(CASE WHEN PickedQty < OrderedQty THEN 1 ELSE 0 END)       AS PartiallyPicked,
       AVG(OrderedQty * 1.0)                                         AS AvgOrderedQty
FROM f
GROUP BY CASE WHEN InvoiceID IS NULL THEN 'No invoice' ELSE 'Invoiced' END;

-- F1c. Potensi revenue (tanpa pajak) dari order yang tidak pernah ditagih
SELECT COUNT(DISTINCT o.OrderID)        AS Orders,
       SUM(ol.Quantity * ol.UnitPrice)  AS PotentialRevenueExTax
FROM Sales.Orders o
JOIN Sales.OrderLines ol ON ol.OrderID = o.OrderID
WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID);

/* ---------------- F2. Sebaran keterlambatan ---------------- */

-- F2a. Rentang selisih hari (negatif = lebih awal dari jadwal)
SELECT MIN(DaysVsExpected) AS MinDays, MAX(DaysVsExpected) AS MaxDays,
       AVG(DaysVsExpected * 1.0) AS AvgDays
FROM reporting.vw_order_fulfillment
WHERE DaysVsExpected IS NOT NULL;

-- F2b. Ringkasan per kelompok keterlambatan
SELECT CASE
           WHEN DaysVsExpected < 0              THEN '1. Early'
           WHEN DaysVsExpected = 0              THEN '2. On expected date'
           WHEN DaysVsExpected BETWEEN 1 AND 3  THEN '3. Late 1-3 days'
           WHEN DaysVsExpected BETWEEN 4 AND 7  THEN '4. Late 4-7 days'
           ELSE                                      '5. Late 8+ days'
       END AS Bucket,
       COUNT(*) AS Orders,
       COUNT(*) * 1.0 / SUM(COUNT(*)) OVER () AS Pct
FROM reporting.vw_order_fulfillment
WHERE DaysVsExpected IS NOT NULL
GROUP BY CASE
           WHEN DaysVsExpected < 0              THEN '1. Early'
           WHEN DaysVsExpected = 0              THEN '2. On expected date'
           WHEN DaysVsExpected BETWEEN 1 AND 3  THEN '3. Late 1-3 days'
           WHEN DaysVsExpected BETWEEN 4 AND 7  THEN '4. Late 4-7 days'
           ELSE                                      '5. Late 8+ days'
       END
ORDER BY Bucket;

/* ---------------- F3. Baris dengan profit negatif ---------------- */

-- F3a. Besarnya kerugian dibanding total profit
SELECT COUNT(*)        AS LossLines,
       SUM(LineProfit) AS TotalLoss,
       (SELECT SUM(LineProfit) FROM Sales.InvoiceLines) AS TotalProfitAllLines
FROM Sales.InvoiceLines
WHERE LineProfit < 0;

-- F3b. Produk dengan kerugian terbesar: harga jual vs harga list vs biaya terakhir
SELECT TOP 15 si.StockItemName,
       COUNT(*)           AS LossLines,
       SUM(il.LineProfit) AS TotalLoss,
       AVG(il.UnitPrice)  AS AvgInvoicePrice,
       MAX(si.UnitPrice)  AS ListPrice,
       MAX(h.LastCostPrice) AS LastCostPrice
FROM Sales.InvoiceLines il
JOIN Warehouse.StockItems si         ON si.StockItemID = il.StockItemID
JOIN Warehouse.StockItemHoldings h   ON h.StockItemID  = si.StockItemID
WHERE il.LineProfit < 0
GROUP BY si.StockItemName
ORDER BY TotalLoss ASC;

-- F3c. Baris rugi per tahun dan kategori pelanggan
SELECT InvoiceYear, CustomerCategoryName,
       COUNT(*)        AS LossLines,
       SUM(LineProfit) AS TotalLoss
FROM reporting.vw_sales_lines
WHERE LineProfit < 0
GROUP BY InvoiceYear, CustomerCategoryName
ORDER BY InvoiceYear, TotalLoss ASC;
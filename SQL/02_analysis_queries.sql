/* =====================================================================
   02_analysis_queries.sql
   Query analisis bertingkat. Jalankan setelah 01_reporting_views.sql.
   Catatan: data berakhir 2016-05-31, jadi 2016 hanya 5 bulan.
   Bandingkan tahun dengan periode yang sama (Jan-Mei) atau per bulan.
   Credit note ikut dihitung (menetralkan penjualan). Sesuaikan setelah
   melihat hasil P4 di 00_profiling.sql.
   ===================================================================== */
USE WideWorldImporters;
GO

/* ---------------- LEVEL 1: Agregasi dasar ---------------- */

-- Q1. Ringkasan tahunan: revenue, profit, margin
SELECT InvoiceYear,
       COUNT(DISTINCT InvoiceID)                           AS Invoices,
       SUM(NetRevenue)                                     AS NetRevenue,
       SUM(LineProfit)                                     AS Profit,
       SUM(LineProfit) * 1.0 / NULLIF(SUM(NetRevenue), 0)  AS MarginPct
FROM reporting.vw_sales_lines
GROUP BY InvoiceYear
ORDER BY InvoiceYear;

-- Q2. Profit dan margin per kategori pelanggan
SELECT CustomerCategoryName,
       COUNT(DISTINCT CustomerID)                          AS Customers,
       SUM(NetRevenue)                                     AS NetRevenue,
       SUM(LineProfit)                                     AS Profit,
       SUM(LineProfit) * 1.0 / NULLIF(SUM(NetRevenue), 0)  AS MarginPct
FROM reporting.vw_sales_lines
GROUP BY CustomerCategoryName
ORDER BY Profit DESC;

-- Q3. Performa per sales territory
SELECT SalesTerritory,
       SUM(NetRevenue)                                     AS NetRevenue,
       SUM(LineProfit)                                     AS Profit,
       SUM(LineProfit) * 1.0 / NULLIF(SUM(NetRevenue), 0)  AS MarginPct
FROM reporting.vw_sales_lines
GROUP BY SalesTerritory
ORDER BY Profit DESC;

-- Q4. Top 10 pelanggan berdasarkan profit
SELECT TOP 10 CustomerName,
       SUM(NetRevenue) AS NetRevenue,
       SUM(LineProfit) AS Profit,
       SUM(LineProfit) * 1.0 / NULLIF(SUM(NetRevenue), 0) AS MarginPct
FROM reporting.vw_sales_lines
GROUP BY CustomerName
ORDER BY Profit DESC;

/* ---------------- LEVEL 2: CTE dan window function ---------------- */

-- Q5. Tren bulanan + moving average 3 bulan
WITH m AS (
    SELECT InvoiceMonthStart, SUM(NetRevenue) AS NetRevenue, SUM(LineProfit) AS Profit
    FROM reporting.vw_sales_lines
    GROUP BY InvoiceMonthStart
)
SELECT InvoiceMonthStart, NetRevenue, Profit,
       AVG(NetRevenue) OVER (ORDER BY InvoiceMonthStart ROWS BETWEEN 2 PRECEDING AND CURRENT ROW) AS Revenue_MA3
FROM m
ORDER BY InvoiceMonthStart;

-- Q6. Pertumbuhan year-over-year per bulan (bulan yang sama, tahun berbeda)
WITH m AS (
    SELECT InvoiceYear, InvoiceMonth, SUM(NetRevenue) AS NetRevenue
    FROM reporting.vw_sales_lines
    GROUP BY InvoiceYear, InvoiceMonth
),
l AS (
    SELECT *, LAG(NetRevenue) OVER (PARTITION BY InvoiceMonth ORDER BY InvoiceYear) AS PrevYearRevenue
    FROM m
)
SELECT InvoiceYear, InvoiceMonth, NetRevenue, PrevYearRevenue,
       (NetRevenue - PrevYearRevenue) * 1.0 / NULLIF(PrevYearRevenue, 0) AS YoYPct
FROM l
ORDER BY InvoiceYear, InvoiceMonth;

-- Q7. Ranking produk berdasarkan margin (hanya produk dengan revenue cukup besar)
WITH p AS (
    SELECT StockItemID, StockItemName,
           SUM(NetRevenue) AS NetRevenue,
           SUM(LineProfit) AS Profit,
           SUM(LineProfit) * 1.0 / NULLIF(SUM(NetRevenue), 0) AS MarginPct
    FROM reporting.vw_sales_lines
    GROUP BY StockItemID, StockItemName
    HAVING SUM(NetRevenue) > 10000
)
SELECT *, RANK() OVER (ORDER BY MarginPct DESC) AS MarginRank
FROM p
ORDER BY MarginRank;

-- Q8. Analisis Pareto pelanggan: berapa % pelanggan menghasilkan 80% profit?
WITH c AS (
    SELECT CustomerID, CustomerName, SUM(LineProfit) AS Profit
    FROM reporting.vw_sales_lines
    GROUP BY CustomerID, CustomerName
),
r AS (
    SELECT *,
           ROW_NUMBER() OVER (ORDER BY Profit DESC) AS rn,
           COUNT(*)     OVER ()                      AS n,
           SUM(Profit)  OVER (ORDER BY Profit DESC ROWS UNBOUNDED PRECEDING) AS CumProfit,
           SUM(Profit)  OVER ()                      AS TotalProfit
    FROM c
)
SELECT rn, CustomerName, Profit,
       rn * 1.0 / n                  AS CumCustomerPct,
       CumProfit * 1.0 / TotalProfit AS CumProfitPct
FROM r
ORDER BY rn;

-- Q9. Pelanggan revenue besar tapi margin di bawah rata-rata (kandidat evaluasi harga/diskon)
WITH c AS (
    SELECT CustomerID, CustomerName,
           SUM(NetRevenue) AS NetRevenue,
           SUM(LineProfit) AS Profit
    FROM reporting.vw_sales_lines
    GROUP BY CustomerID, CustomerName
),
s AS (
    SELECT *,
           Profit * 1.0 / NULLIF(NetRevenue, 0)                          AS MarginPct,
           NTILE(4) OVER (ORDER BY NetRevenue DESC)                      AS RevenueQuartile,
           SUM(Profit) OVER () * 1.0 / NULLIF(SUM(NetRevenue) OVER (), 0) AS OverallMargin
    FROM c
)
SELECT CustomerName, NetRevenue, Profit, MarginPct, OverallMargin
FROM s
WHERE RevenueQuartile = 1 AND MarginPct < OverallMargin
ORDER BY NetRevenue DESC;

-- Q10. Ranking salesperson di dalam setiap territory
WITH sp AS (
    SELECT SalesTerritory, SalespersonName,
           SUM(NetRevenue) AS NetRevenue,
           SUM(LineProfit) AS Profit
    FROM reporting.vw_sales_lines
    GROUP BY SalesTerritory, SalespersonName
)
SELECT SalesTerritory, SalespersonName, NetRevenue, Profit,
       RANK() OVER (PARTITION BY SalesTerritory ORDER BY Profit DESC) AS RankInTerritory
FROM sp
ORDER BY SalesTerritory, RankInTerritory;

/* ---------------- LEVEL 3: Segmentasi dan operasional ---------------- */

-- Q11. Segmentasi RFM. Tanggal acuan = tanggal terakhir di data, BUKAN GETDATE().
DECLARE @ref date = (SELECT MAX(InvoiceDate) FROM Sales.Invoices);

WITH rfm AS (
    SELECT CustomerID, CustomerName,
           DATEDIFF(DAY, MAX(InvoiceDate), @ref) AS Recency,
           COUNT(DISTINCT InvoiceID)             AS Frequency,
           SUM(NetRevenue)                       AS Monetary
    FROM reporting.vw_sales_lines
    GROUP BY CustomerID, CustomerName
),
sc AS (
    SELECT *,
           NTILE(4) OVER (ORDER BY Recency DESC) AS R,   -- 4 = paling baru
           NTILE(4) OVER (ORDER BY Frequency)    AS F,
           NTILE(4) OVER (ORDER BY Monetary)     AS M
    FROM rfm
)
SELECT CustomerID, CustomerName, Recency, Frequency, Monetary, R, F, M,
       CASE
           WHEN R >= 3 AND F >= 3 AND M >= 3 THEN 'Champions'
           WHEN R <= 2 AND F >= 3            THEN 'At Risk'
           WHEN R >= 3 AND F <= 2            THEN 'New / Low Frequency'
           ELSE 'Others'
       END AS Segment
FROM sc
ORDER BY Monetary DESC;
GO

-- Q12. Status pengiriman per tahun order (On time / Late / dst)
SELECT YEAR(OrderDate) AS OrderYear,
       DeliveryStatus,
       COUNT(*) AS Orders,
       COUNT(*) * 1.0 / SUM(COUNT(*)) OVER (PARTITION BY YEAR(OrderDate)) AS Pct
FROM reporting.vw_order_fulfillment
GROUP BY YEAR(OrderDate), DeliveryStatus
ORDER BY OrderYear, DeliveryStatus;

-- Q13. Tingkat keterlambatan per metode pengiriman
SELECT DeliveryMethodName,
       COUNT(*) AS DeliveredOrders,
       SUM(CASE WHEN DeliveryStatus = 'Late' THEN 1 ELSE 0 END) AS LateOrders,
       SUM(CASE WHEN DeliveryStatus = 'Late' THEN 1 ELSE 0 END) * 1.0 / COUNT(*) AS LateRate,
       AVG(DaysVsExpected * 1.0) AS AvgDaysVsExpected
FROM reporting.vw_order_fulfillment
WHERE DeliveryStatus IN ('On time', 'Late')
GROUP BY DeliveryMethodName
ORDER BY LateRate DESC;

-- Q14. Fill rate produk: berapa persen kuantitas order yang berhasil dipenuhi (picked)?
SELECT TOP 20 si.StockItemName,
       SUM(ol.Quantity)       AS OrderedQty,
       SUM(ol.PickedQuantity) AS PickedQty,
       SUM(ol.PickedQuantity) * 1.0 / NULLIF(SUM(ol.Quantity), 0) AS FillRate
FROM Sales.OrderLines ol
JOIN Warehouse.StockItems si ON si.StockItemID = ol.StockItemID
GROUP BY si.StockItemName
HAVING SUM(ol.Quantity) > 1000
ORDER BY FillRate ASC;

-- Q15. Piutang berjalan: 10 pelanggan dengan saldo terutang terbesar
SELECT TOP 10 c.CustomerName,
       SUM(ct.OutstandingBalance) AS OutstandingBalance
FROM Sales.CustomerTransactions ct
JOIN Sales.Customers c ON c.CustomerID = ct.CustomerID
WHERE ct.IsFinalized = 0
GROUP BY c.CustomerName
ORDER BY OutstandingBalance DESC;

/* ---------------- BONUS: Inventori dan pembelian ---------------- */

-- Q16. Produk di bawah reorder level
SELECT si.StockItemName, h.QuantityOnHand, h.ReorderLevel, h.TargetStockLevel,
       h.ReorderLevel - h.QuantityOnHand AS ShortfallVsReorder
FROM Warehouse.StockItemHoldings h
JOIN Warehouse.StockItems si ON si.StockItemID = h.StockItemID
WHERE h.QuantityOnHand < h.ReorderLevel
ORDER BY ShortfallVsReorder DESC;

-- Q17. Keterlambatan supplier: rata-rata hari penerimaan vs ExpectedDeliveryDate
SELECT s.SupplierName,
       COUNT(*) AS ReceivedLines,
       AVG(DATEDIFF(DAY, po.ExpectedDeliveryDate, pol.LastReceiptDate) * 1.0) AS AvgDaysLate
FROM Purchasing.PurchaseOrderLines pol
JOIN Purchasing.PurchaseOrders po ON po.PurchaseOrderID = pol.PurchaseOrderID
JOIN Purchasing.Suppliers s       ON s.SupplierID = po.SupplierID
WHERE pol.LastReceiptDate IS NOT NULL
GROUP BY s.SupplierName
ORDER BY AvgDaysLate DESC;
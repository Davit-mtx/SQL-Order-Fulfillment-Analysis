/* =====================================================================
   06_dashboard_views_and_checks.sql
   Tahap penutup SQL. Tiga bagian:
     A. Verifikasi satuan stok (apakah stok dan order memakai satuan yang sama?)
     B. View khusus dashboard (Power BI / Python membaca view ini)
     C. Rekonsiliasi: setiap view dicocokkan dengan angka yang sudah
        ditemukan di tahap sebelumnya (nilai yang diharapkan ada di komentar)
   Prasyarat: 01_reporting_views.sql sudah dijalankan.
   Setiap blok dipisah GO supaya satu error tidak membatalkan blok lain.
   ===================================================================== */
USE WideWorldImporters;
GO

/* =====================================================================
   BAGIAN A. VERIFIKASI SATUAN STOK
   ===================================================================== */

-- U1. Apakah total pergerakan stok (transaksi) = stok saat ini (holdings)?
--     Jika semua item cocok, tabel transaksi bisa dipakai untuk merekonstruksi stok per bulan.
WITH mv AS (
    SELECT StockItemID, SUM(Quantity) AS NetMovementQty
    FROM Warehouse.StockItemTransactions
    GROUP BY StockItemID
)
SELECT COUNT(*) AS Items,
       SUM(CASE WHEN mv.NetMovementQty = h.QuantityOnHand THEN 1 ELSE 0 END) AS ItemsMatchingOnHand
FROM Warehouse.StockItemHoldings h
LEFT JOIN mv ON mv.StockItemID = h.StockItemID;
GO

-- U2. Apakah kuantitas di invoice = kuantitas keluar di transaksi stok? (satuan order = satuan stok?)
WITH inv AS (
    SELECT StockItemID, SUM(Quantity) AS InvoicedQty
    FROM Sales.InvoiceLines
    GROUP BY StockItemID
),
iss AS (
    SELECT StockItemID, -SUM(Quantity) AS IssuedQty
    FROM Warehouse.StockItemTransactions
    WHERE CustomerID IS NOT NULL
    GROUP BY StockItemID
)
SELECT COUNT(*) AS Items,
       SUM(CASE WHEN inv.InvoicedQty = iss.IssuedQty THEN 1 ELSE 0 END) AS ItemsMatching
FROM inv
JOIN iss ON iss.StockItemID = inv.StockItemID;
GO

-- U3. Detail sembilan produk di balik order yang belum ditagih:
--     ukuran order tipikal vs stok target (dan vs isi per outer).
SELECT si.StockItemName,
       si.QuantityPerOuter,
       h.QuantityOnHand,
       h.ReorderLevel,
       h.TargetStockLevel,
       (SELECT SUM(ol.Quantity)       FROM Sales.OrderLines ol WHERE ol.StockItemID = si.StockItemID) AS TotalOrderedQty,
       (SELECT AVG(ol.Quantity * 1.0) FROM Sales.OrderLines ol WHERE ol.StockItemID = si.StockItemID) AS AvgQtyPerOrderLine
FROM Warehouse.StockItems si
JOIN Warehouse.StockItemHoldings h ON h.StockItemID = si.StockItemID
WHERE si.StockItemID IN (
    SELECT DISTINCT ol2.StockItemID
    FROM Sales.Orders o2
    JOIN Sales.OrderLines ol2 ON ol2.OrderID = o2.OrderID
    WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i2 WHERE i2.OrderID = o2.OrderID)
)
ORDER BY si.StockItemName;
GO

/* =====================================================================
   BAGIAN B. VIEW DASHBOARD
   ===================================================================== */

-- V1. Status backorder. Grain: 1 baris = 1 order backorder (7.538 baris).
--     Backorder mewarisi OrderDate dan ExpectedDeliveryDate dari order asal,
--     jadi ukuran yang bermakna adalah DaysToInvoice, bukan "terlambat".
--     ObservationDays dipakai agar kohort muda tidak dibandingkan dengan kohort tua.
CREATE OR ALTER VIEW reporting.vw_backorder_status AS
WITH mx AS (
    SELECT MAX(OrderDate) AS MaxOrderDate FROM Sales.Orders
),
bo AS (
    SELECT OrderID AS OriginalOrderID, BackorderOrderID
    FROM Sales.Orders
    WHERE BackorderOrderID IS NOT NULL
),
ol AS (
    SELECT OrderID,
           SUM(Quantity)             AS OrderedQty,
           SUM(Quantity * UnitPrice) AS PotentialRevenueExTax
    FROM Sales.OrderLines
    GROUP BY OrderID
)
SELECT b.OrderID AS BackorderOrderID,
       bo.OriginalOrderID,
       b.CustomerID,
       b.OrderDate,
       YEAR(b.OrderDate)  AS OrderYear,
       b.ExpectedDeliveryDate,
       i.InvoiceID,
       i.InvoiceDate,
       d.DaysToInvoice,
       CASE WHEN i.InvoiceID IS NULL THEN 0 ELSE 1 END AS IsInvoiced,
       CASE WHEN d.DaysToInvoice IS NULL THEN '6. Not invoiced by data end'
            WHEN d.DaysToInvoice <= 7    THEN '1. 0-7 days'
            WHEN d.DaysToInvoice <= 30   THEN '2. 8-30 days'
            WHEN d.DaysToInvoice <= 90   THEN '3. 31-90 days'
            WHEN d.DaysToInvoice <= 365  THEN '4. 91-365 days'
            ELSE                              '5. Over 365 days'
       END AS TimeToFulfil,
       DATEDIFF(DAY, b.OrderDate, mx.MaxOrderDate) AS ObservationDays,
       ol.OrderedQty,
       ol.PotentialRevenueExTax
FROM bo
JOIN Sales.Orders b          ON b.OrderID = bo.BackorderOrderID
LEFT JOIN Sales.Invoices i   ON i.OrderID = b.OrderID AND i.IsCreditNote = 0
CROSS APPLY (SELECT DATEDIFF(DAY, b.OrderDate, i.InvoiceDate) AS DaysToInvoice) d
JOIN ol                      ON ol.OrderID = b.OrderID
CROSS JOIN mx;
GO

-- V2. Baris order yang belum ditagih. Grain: 1 baris = 1 order line.
CREATE OR ALTER VIEW reporting.vw_unfulfilled_order_lines AS
SELECT o.OrderID,
       o.OrderDate,
       YEAR(o.OrderDate) AS OrderYear,
       o.CustomerID,
       c.CustomerName,
       ol.StockItemID,
       si.StockItemName,
       ol.Quantity,
       ol.PickedQuantity,
       ol.UnitPrice,
       ol.Quantity * ol.UnitPrice AS PotentialRevenueExTax,
       CASE WHEN EXISTS (SELECT 1 FROM Sales.Orders x WHERE x.BackorderOrderID = o.OrderID)
            THEN 1 ELSE 0 END AS IsBackorderOrder
FROM Sales.Orders o
JOIN Sales.OrderLines ol     ON ol.OrderID = o.OrderID
JOIN Sales.Customers c       ON c.CustomerID = o.CustomerID
JOIN Warehouse.StockItems si ON si.StockItemID = ol.StockItemID
WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID);
GO

-- V3. Anomali harga. Grain: 1 baris = 1 produk yang pernah terjual rugi.
--     Catatan: LastCostPrice adalah biaya TERAKHIR, bukan biaya saat penjualan,
--     jadi klasifikasi AnomalyType adalah pendekatan.
CREATE OR ALTER VIEW reporting.vw_pricing_anomalies AS
SELECT si.StockItemID,
       si.StockItemName,
       si.UnitPrice        AS ListPrice,
       h.LastCostPrice,
       si.UnitPrice - h.LastCostPrice AS ListMinusCost,
       COUNT(*)            AS TotalLines,
       SUM(CASE WHEN il.LineProfit < 0 THEN 1 ELSE 0 END)                AS LossLines,
       SUM(CASE WHEN il.LineProfit < 0 THEN il.LineProfit ELSE 0 END)    AS LossAmount,
       SUM(il.LineProfit)  AS TotalProfit,
       AVG(il.UnitPrice)   AS AvgInvoicePrice,
       MIN(il.UnitPrice)   AS MinInvoicePrice,
       1 - AVG(il.UnitPrice) / NULLIF(si.UnitPrice, 0) AS AvgDiscountVsList,
       CASE WHEN si.UnitPrice < h.LastCostPrice     THEN 'List price below cost'
            WHEN AVG(il.UnitPrice) < h.LastCostPrice THEN 'Discounted below cost'
            ELSE                                          'Mixed / other'
       END AS AnomalyType
FROM Sales.InvoiceLines il
JOIN Warehouse.StockItems si        ON si.StockItemID = il.StockItemID
JOIN Warehouse.StockItemHoldings h  ON h.StockItemID  = si.StockItemID
GROUP BY si.StockItemID, si.StockItemName, si.UnitPrice, h.LastCostPrice
HAVING SUM(CASE WHEN il.LineProfit < 0 THEN 1 ELSE 0 END) > 0;
GO

-- V4. Fill rate per produk. Grain: 1 baris = 1 produk.
CREATE OR ALTER VIEW reporting.vw_item_fill_rate AS
SELECT si.StockItemID,
       si.StockItemName,
       SUM(ol.Quantity)       AS OrderedQty,
       SUM(ol.PickedQuantity) AS PickedQty,
       SUM(ol.PickedQuantity) * 1.0 / NULLIF(SUM(ol.Quantity), 0) AS FillRate,
       h.QuantityOnHand,
       h.ReorderLevel,
       h.TargetStockLevel,
       CASE WHEN h.QuantityOnHand < h.ReorderLevel THEN 1 ELSE 0 END AS BelowReorder
FROM Sales.OrderLines ol
JOIN Warehouse.StockItems si        ON si.StockItemID = ol.StockItemID
JOIN Warehouse.StockItemHoldings h  ON h.StockItemID  = si.StockItemID
GROUP BY si.StockItemID, si.StockItemName, h.QuantityOnHand, h.ReorderLevel, h.TargetStockLevel;
GO

-- V5. Stok vs permintaan per bulan. Grain: 1 baris = produk x bulan.
--     MonthEndStock = akumulasi pergerakan stok; valid jika U1 menunjukkan semua item cocok.
CREATE OR ALTER VIEW reporting.vw_stock_demand_monthly AS
WITH demand AS (
    SELECT ol.StockItemID,
           DATEFROMPARTS(YEAR(o.OrderDate), MONTH(o.OrderDate), 1) AS MonthStart,
           SUM(ol.Quantity)       AS OrderedQty,
           SUM(ol.PickedQuantity) AS PickedQty
    FROM Sales.OrderLines ol
    JOIN Sales.Orders o ON o.OrderID = ol.OrderID
    GROUP BY ol.StockItemID, DATEFROMPARTS(YEAR(o.OrderDate), MONTH(o.OrderDate), 1)
),
movement AS (
    SELECT t.StockItemID,
           DATEFROMPARTS(YEAR(t.TransactionOccurredWhen), MONTH(t.TransactionOccurredWhen), 1) AS MonthStart,
           SUM(t.Quantity)                                            AS NetMovementQty,
           SUM(CASE WHEN t.Quantity > 0 THEN t.Quantity ELSE 0 END)   AS InflowQty,
           -SUM(CASE WHEN t.Quantity < 0 THEN t.Quantity ELSE 0 END)  AS OutflowQty
    FROM Warehouse.StockItemTransactions t
    GROUP BY t.StockItemID,
             DATEFROMPARTS(YEAR(t.TransactionOccurredWhen), MONTH(t.TransactionOccurredWhen), 1)
),
keys AS (
    SELECT StockItemID, MonthStart FROM demand
    UNION
    SELECT StockItemID, MonthStart FROM movement
)
SELECT k.StockItemID,
       si.StockItemName,
       k.MonthStart,
       ISNULL(d.OrderedQty, 0)      AS OrderedQty,
       ISNULL(d.PickedQty, 0)       AS PickedQty,
       ISNULL(m.InflowQty, 0)       AS InflowQty,
       ISNULL(m.OutflowQty, 0)      AS OutflowQty,
       ISNULL(m.NetMovementQty, 0)  AS NetMovementQty,
       SUM(ISNULL(m.NetMovementQty, 0)) OVER (
            PARTITION BY k.StockItemID ORDER BY k.MonthStart ROWS UNBOUNDED PRECEDING) AS MonthEndStock
FROM keys k
JOIN Warehouse.StockItems si ON si.StockItemID = k.StockItemID
LEFT JOIN demand d   ON d.StockItemID = k.StockItemID AND d.MonthStart = k.MonthStart
LEFT JOIN movement m ON m.StockItemID = k.StockItemID AND m.MonthStart = k.MonthStart;
GO

-- V6. Segmentasi RFM (revisi). Hasil Q11 menunjukkan skor recency berbasis kuartil
--     menandai pelanggan yang baru membeli 7 hari lalu sebagai "At Risk", karena
--     hampir semua pelanggan aktif dan recency-nya rapat. Di sini recency memakai
--     ambang absolut (30 dan 90 hari: asumsi bisnis, sesuaikan jika perlu),
--     sedangkan Frequency dan Monetary tetap memakai kuartil.
CREATE OR ALTER VIEW reporting.vw_customer_rfm AS
WITH ref AS (
    SELECT MAX(InvoiceDate) AS RefDate FROM Sales.Invoices
),
rfm AS (
    SELECT s.CustomerID,
           s.CustomerName,
           s.CustomerCategoryName,
           DATEDIFF(DAY, MAX(s.InvoiceDate), MAX(r.RefDate)) AS RecencyDays,
           COUNT(DISTINCT s.InvoiceID) AS Frequency,
           SUM(s.NetRevenue)           AS Monetary,
           SUM(s.LineProfit)           AS Profit
    FROM reporting.vw_sales_lines s
    CROSS JOIN ref r
    GROUP BY s.CustomerID, s.CustomerName, s.CustomerCategoryName
),
sc AS (
    SELECT *,
           NTILE(4) OVER (ORDER BY Frequency) AS F_Score,
           NTILE(4) OVER (ORDER BY Monetary)  AS M_Score
    FROM rfm
)
SELECT CustomerID, CustomerName, CustomerCategoryName,
       RecencyDays, Frequency, Monetary, Profit, F_Score, M_Score,
       CASE WHEN RecencyDays <= 30 THEN 'Active (<=30d)'
            WHEN RecencyDays <= 90 THEN 'Cooling (31-90d)'
            ELSE                        'Dormant (>90d)'
       END AS RecencyStatus,
       CASE WHEN RecencyDays <= 30 AND F_Score >= 3 AND M_Score >= 3 THEN 'Champions'
            WHEN RecencyDays <= 30                                   THEN 'Active - Lower value'
            WHEN RecencyDays <= 90 AND M_Score >= 3                  THEN 'Cooling - High value'
            WHEN RecencyDays <= 90                                   THEN 'Cooling - Lower value'
            WHEN M_Score >= 3                                        THEN 'Dormant - High value (win-back)'
            ELSE                                                          'Dormant - Lower value'
       END AS Segment
FROM sc;
GO

/* =====================================================================
   BAGIAN C. REKONSILIASI (cocokkan dengan nilai yang diharapkan)
   ===================================================================== */

-- R1. vw_backorder_status. Diharapkan: Backorders 7538, Invoiced 4458, NotInvoiced 3080
SELECT COUNT(*) AS Backorders,
       SUM(IsInvoiced) AS Invoiced,
       COUNT(*) - SUM(IsInvoiced) AS NotInvoiced
FROM reporting.vw_backorder_status;
GO

-- R2. vw_unfulfilled_order_lines. Diharapkan: Orders 3085, Products 9, PotentialRevenueExTax 5372935.20
SELECT COUNT(DISTINCT OrderID)     AS Orders,
       COUNT(DISTINCT StockItemID) AS Products,
       SUM(PotentialRevenueExTax)  AS PotentialRevenueExTax
FROM reporting.vw_unfulfilled_order_lines;
GO

-- R3. vw_pricing_anomalies. Diharapkan: LossLines 4626, LossAmount -320493.55
SELECT COUNT(*) AS Products, SUM(LossLines) AS LossLines, SUM(LossAmount) AS LossAmount
FROM reporting.vw_pricing_anomalies;
GO

-- R4. vw_customer_rfm. Diharapkan: Customers 663, NetRevenue 172261341.20, Profit 85729180.90
SELECT COUNT(*) AS Customers, SUM(Monetary) AS NetRevenue, SUM(Profit) AS Profit
FROM reporting.vw_customer_rfm;
GO

-- R5. vw_item_fill_rate harus sama dengan tabel sumber (dua baris hasil harus identik)
SELECT 'view'   AS Source, SUM(OrderedQty) AS OrderedQty, SUM(PickedQty) AS PickedQty
FROM reporting.vw_item_fill_rate
UNION ALL
SELECT 'source', SUM(Quantity), SUM(PickedQuantity)
FROM Sales.OrderLines;
GO

-- R6. vw_stock_demand_monthly: stok akhir per produk harus = QuantityOnHand
WITH lastm AS (
    SELECT StockItemID, MonthEndStock,
           ROW_NUMBER() OVER (PARTITION BY StockItemID ORDER BY MonthStart DESC) AS rn
    FROM reporting.vw_stock_demand_monthly
)
SELECT COUNT(*) AS Items,
       SUM(CASE WHEN l.MonthEndStock = h.QuantityOnHand THEN 1 ELSE 0 END) AS ItemsMatching
FROM lastm l
JOIN Warehouse.StockItemHoldings h ON h.StockItemID = l.StockItemID
WHERE l.rn = 1;
GO

/* =====================================================================
   BAGIAN D. PEMBACAAN HASIL
   ===================================================================== */

-- X1. Linimasa tahunan sembilan produk bermasalah: permintaan, pick, penerimaan stok, stok terendah
SELECT v.StockItemName,
       YEAR(v.MonthStart)   AS Yr,
       SUM(v.OrderedQty)    AS OrderedQty,
       SUM(v.PickedQty)     AS PickedQty,
       SUM(v.InflowQty)     AS InflowQty,
       SUM(v.OutflowQty)    AS OutflowQty,
       MIN(v.MonthEndStock) AS MinMonthEndStock
FROM reporting.vw_stock_demand_monthly v
WHERE v.StockItemID IN (SELECT StockItemID FROM reporting.vw_unfulfilled_order_lines)
GROUP BY v.StockItemName, YEAR(v.MonthStart)
ORDER BY v.StockItemName, Yr;
GO

-- X2. Sebaran segmen RFM baru dan rentang recency
SELECT Segment, COUNT(*) AS Customers, SUM(Monetary) AS NetRevenue,
       MIN(RecencyDays) AS MinRecency, MAX(RecencyDays) AS MaxRecency
FROM reporting.vw_customer_rfm
GROUP BY Segment
ORDER BY NetRevenue DESC;
GO
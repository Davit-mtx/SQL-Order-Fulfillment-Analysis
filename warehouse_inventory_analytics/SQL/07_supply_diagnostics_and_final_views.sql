/* =====================================================================
   07_supply_diagnostics_and_final_views.sql
   Langkah terakhir tahap SQL. Dipicu hasil 06:
     - U1 dan R6 gagal (0 dari 227 produk: total pergerakan transaksi stok
       TIDAK sama dengan QuantityOnHand). X1 menunjukkan inflow jutaan unit
       untuk produk yang permintaannya ~20 ribu unit per tahun.
       Akibatnya kolom MonthEndStock di vw_stock_demand_monthly (06, V5)
       TIDAK VALID dan view itu diganti di Bagian C.
     - Penyebab backorder masih berupa dugaan. Bagian B membandingkan
       sembilan produk bermasalah dengan produk lain memakai data pembelian.
   Prasyarat: 01 dan 06 sudah dijalankan.
   Setiap blok dipisah GO supaya satu error tidak membatalkan blok lain.
   ===================================================================== */
USE WideWorldImporters;
GO

/* =====================================================================
   BAGIAN A. DIAGNOSIS: mengapa transaksi stok tidak cocok dengan holdings?
   ===================================================================== */

-- D1. Pergerakan stok per jenis transaksi
SELECT t.TransactionTypeID,
       tt.TransactionTypeName,
       COUNT(*) AS Txns,
       SUM(CASE WHEN t.Quantity > 0 THEN t.Quantity ELSE 0 END)  AS InflowQty,
       -SUM(CASE WHEN t.Quantity < 0 THEN t.Quantity ELSE 0 END) AS OutflowQty
FROM Warehouse.StockItemTransactions t
JOIN Application.TransactionTypes tt ON tt.TransactionTypeID = t.TransactionTypeID
GROUP BY t.TransactionTypeID, tt.TransactionTypeName
ORDER BY t.TransactionTypeID;
GO

-- D1b. Pembanding: total unit yang diterima menurut tabel pembelian
--      (jika jauh lebih kecil dari InflowQty di D1, sisi penerimaan di tabel transaksi tidak bisa dipakai)
SELECT SUM(pol.OrderedOuters  * si.QuantityPerOuter) AS PurchasedUnits,
       SUM(pol.ReceivedOuters * si.QuantityPerOuter) AS ReceivedUnits
FROM Purchasing.PurchaseOrderLines pol
JOIN Warehouse.StockItems si ON si.StockItemID = pol.StockItemID;
GO

/* =====================================================================
   BAGIAN B. PASOKAN VS PERMINTAAN (berbasis tabel pembelian)
   ===================================================================== */

-- V7. Pasokan vs permintaan per produk. Grain: 1 baris = 1 produk yang pernah dipesan.
--     Satuan: unit. Pembelian dikonversi dari outer ke unit dengan QuantityPerOuter.
CREATE OR ALTER VIEW reporting.vw_item_supply_demand AS
WITH span AS (
    SELECT DATEDIFF(DAY, MIN(OrderDate), MAX(OrderDate)) + 1 AS Days FROM Sales.Orders
),
prob AS (
    SELECT DISTINCT ol.StockItemID
    FROM Sales.Orders o
    JOIN Sales.OrderLines ol ON ol.OrderID = o.OrderID
    WHERE NOT EXISTS (SELECT 1 FROM Sales.Invoices i WHERE i.OrderID = o.OrderID)
),
d AS (
    SELECT StockItemID,
           SUM(Quantity)       AS OrderedQty,
           SUM(PickedQuantity) AS PickedQty
    FROM Sales.OrderLines
    GROUP BY StockItemID
),
s AS (
    SELECT pol.StockItemID,
           SUM(pol.OrderedOuters  * si2.QuantityPerOuter) AS PurchasedUnits,
           SUM(pol.ReceivedOuters * si2.QuantityPerOuter) AS ReceivedUnits
    FROM Purchasing.PurchaseOrderLines pol
    JOIN Warehouse.StockItems si2 ON si2.StockItemID = pol.StockItemID
    GROUP BY pol.StockItemID
)
SELECT si.StockItemID,
       si.StockItemName,
       CASE WHEN p.StockItemID IS NOT NULL THEN 'Backorder-problem items' ELSE 'Other items' END AS ItemGroup,
       si.QuantityPerOuter,
       si.LeadTimeDays,
       h.QuantityOnHand,
       h.ReorderLevel,
       h.TargetStockLevel,
       d.OrderedQty,
       d.PickedQty,
       ISNULL(s.PurchasedUnits, 0) AS PurchasedUnits,
       ISNULL(s.ReceivedUnits, 0)  AS ReceivedUnits,
       d.PickedQty * 1.0 / NULLIF(d.OrderedQty, 0)                    AS FillRate,
       ISNULL(s.ReceivedUnits, 0) * 1.0 / NULLIF(d.OrderedQty, 0)     AS ReceivedToDemand,
       d.OrderedQty * 1.0 / span.Days                                 AS DailyDemandUnits,
       d.OrderedQty * 1.0 / span.Days * si.LeadTimeDays               AS LeadTimeDemandUnits
FROM Warehouse.StockItems si
JOIN Warehouse.StockItemHoldings h ON h.StockItemID = si.StockItemID
JOIN d                             ON d.StockItemID = si.StockItemID
LEFT JOIN s                        ON s.StockItemID = si.StockItemID
LEFT JOIN prob p                   ON p.StockItemID = si.StockItemID
CROSS JOIN span;
GO

-- D2a. Apakah sembilan produk bermasalah dibeli lebih sedikit dari permintaannya dibanding produk lain?
SELECT ItemGroup,
       COUNT(*)           AS Items,
       SUM(OrderedQty)    AS OrderedQty,
       SUM(PickedQty)     AS PickedQty,
       SUM(ReceivedUnits) AS ReceivedUnits,
       SUM(ReceivedUnits) * 1.0 / NULLIF(SUM(OrderedQty), 0) AS ReceivedToDemand,
       SUM(PickedQty)     * 1.0 / NULLIF(SUM(OrderedQty), 0) AS FillRate
FROM reporting.vw_item_supply_demand
GROUP BY ItemGroup;
GO

-- D2b. Rincian sembilan produk bermasalah
SELECT StockItemName, OrderedQty, PickedQty, PurchasedUnits, ReceivedUnits, FillRate, ReceivedToDemand
FROM reporting.vw_item_supply_demand
WHERE ItemGroup = 'Backorder-problem items'
ORDER BY FillRate;
GO

-- D3. Fill rate per tahun order untuk sembilan produk bermasalah
--     (2016 hanya 5 bulan dan backorder baru mungkin masih akan dipenuhi, jadi nilainya cenderung terlalu rendah)
SELECT si.StockItemName,
       SUM(CASE WHEN YEAR(o.OrderDate) = 2013 THEN ol.PickedQuantity ELSE 0 END) * 1.0
         / NULLIF(SUM(CASE WHEN YEAR(o.OrderDate) = 2013 THEN ol.Quantity ELSE 0 END), 0) AS FillRate2013,
       SUM(CASE WHEN YEAR(o.OrderDate) = 2014 THEN ol.PickedQuantity ELSE 0 END) * 1.0
         / NULLIF(SUM(CASE WHEN YEAR(o.OrderDate) = 2014 THEN ol.Quantity ELSE 0 END), 0) AS FillRate2014,
       SUM(CASE WHEN YEAR(o.OrderDate) = 2015 THEN ol.PickedQuantity ELSE 0 END) * 1.0
         / NULLIF(SUM(CASE WHEN YEAR(o.OrderDate) = 2015 THEN ol.Quantity ELSE 0 END), 0) AS FillRate2015,
       SUM(CASE WHEN YEAR(o.OrderDate) = 2016 THEN ol.PickedQuantity ELSE 0 END) * 1.0
         / NULLIF(SUM(CASE WHEN YEAR(o.OrderDate) = 2016 THEN ol.Quantity ELSE 0 END), 0) AS FillRate2016
FROM Sales.OrderLines ol
JOIN Sales.Orders o          ON o.OrderID = ol.OrderID
JOIN Warehouse.StockItems si ON si.StockItemID = ol.StockItemID
WHERE ol.StockItemID IN (SELECT StockItemID FROM reporting.vw_item_supply_demand WHERE ItemGroup = 'Backorder-problem items')
GROUP BY si.StockItemName
ORDER BY si.StockItemName;
GO

-- D4. Uji dugaan "reorder level terlalu rendah": apakah sembilan produk berbeda dari produk lain?
--     Satuan QuantityOnHand/ReorderLevel tidak bisa diverifikasi (U1 gagal), jadi dihitung
--     dalam dua skenario: sebagai unit, dan sebagai outer (dikali QuantityPerOuter).
--     Rasio < 1 berarti reorder level lebih kecil dari permintaan selama lead time.
SELECT ItemGroup,
       COUNT(*) AS Items,
       AVG(ReorderLevel * 1.0 / NULLIF(LeadTimeDemandUnits, 0))                      AS AvgRatio_AsUnits,
       AVG(ReorderLevel * QuantityPerOuter * 1.0 / NULLIF(LeadTimeDemandUnits, 0))   AS AvgRatio_AsOuters,
       SUM(CASE WHEN ReorderLevel < LeadTimeDemandUnits THEN 1 ELSE 0 END)                       AS ItemsBelowLeadDemand_AsUnits,
       SUM(CASE WHEN ReorderLevel * QuantityPerOuter < LeadTimeDemandUnits THEN 1 ELSE 0 END)    AS ItemsBelowLeadDemand_AsOuters
FROM reporting.vw_item_supply_demand
GROUP BY ItemGroup;
GO

/* =====================================================================
   BAGIAN C. PENGGANTI V5 (stok bulanan)
   Inflow dan MonthEndStock dari tabel transaksi dibuang karena tidak
   direkonsiliasi dengan holdings. Sisi pasokan memakai tabel pembelian
   (bulan = LastReceiptDate; ini pendekatan, karena satu baris pembelian
   bisa diterima beberapa kali).
   ===================================================================== */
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
receipts AS (
    SELECT pol.StockItemID,
           DATEFROMPARTS(YEAR(pol.LastReceiptDate), MONTH(pol.LastReceiptDate), 1) AS MonthStart,
           SUM(pol.ReceivedOuters * si2.QuantityPerOuter) AS ReceivedUnits
    FROM Purchasing.PurchaseOrderLines pol
    JOIN Warehouse.StockItems si2 ON si2.StockItemID = pol.StockItemID
    WHERE pol.LastReceiptDate IS NOT NULL
    GROUP BY pol.StockItemID, DATEFROMPARTS(YEAR(pol.LastReceiptDate), MONTH(pol.LastReceiptDate), 1)
),
keys AS (
    SELECT StockItemID, MonthStart FROM demand
    UNION
    SELECT StockItemID, MonthStart FROM receipts
)
SELECT k.StockItemID,
       si.StockItemName,
       k.MonthStart,
       ISNULL(d.OrderedQty, 0)    AS OrderedQty,
       ISNULL(d.PickedQty, 0)     AS PickedQty,
       ISNULL(r.ReceivedUnits, 0) AS ReceivedUnits
FROM keys k
JOIN Warehouse.StockItems si ON si.StockItemID = k.StockItemID
LEFT JOIN demand d   ON d.StockItemID = k.StockItemID AND d.MonthStart = k.MonthStart
LEFT JOIN receipts r ON r.StockItemID = k.StockItemID AND r.MonthStart = k.MonthStart;
GO

-- R7. Rekonsiliasi vw_stock_demand_monthly
--     Diharapkan: OrderedQty 9310904, PickedQty 8950628, dan ReceivedUnits sama dengan baris 'source'.
SELECT 'view' AS Source, SUM(OrderedQty) AS OrderedQty, SUM(PickedQty) AS PickedQty, SUM(ReceivedUnits) AS ReceivedUnits
FROM reporting.vw_stock_demand_monthly
UNION ALL
SELECT 'source',
       (SELECT SUM(Quantity)       FROM Sales.OrderLines),
       (SELECT SUM(PickedQuantity) FROM Sales.OrderLines),
       (SELECT SUM(pol.ReceivedOuters * si.QuantityPerOuter)
          FROM Purchasing.PurchaseOrderLines pol
          JOIN Warehouse.StockItems si ON si.StockItemID = pol.StockItemID
         WHERE pol.LastReceiptDate IS NOT NULL);
GO

-- R8. Jumlah produk di vw_item_supply_demand harus = jumlah produk berbeda di OrderLines
SELECT (SELECT COUNT(*) FROM reporting.vw_item_supply_demand)       AS ItemsInView,
       (SELECT COUNT(DISTINCT StockItemID) FROM Sales.OrderLines)   AS ItemsInOrderLines;
GO
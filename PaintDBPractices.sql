USE PaintingIndustryDB;
GO

-- Query 1
SELECT
    sod.OrderDetailID,
    sod.OrderID,
    so.OrderDate,
    sod.PaintID,
    sod.PackSizeID,
    sod.Quantity,
    sod.Price AS OrderUnitPrice,
    pp.PriceID,
    pp.MRP AS EffectiveMRP,
    pp.EffectiveFrom
FROM dbo.SalesOrderDetails AS sod
INNER JOIN dbo.SalesOrder AS so
    ON sod.OrderID = so.OrderID
OUTER APPLY (
    SELECT TOP (1)
        p.PriceID,
        p.MRP,
        p.EffectiveFrom
    FROM dbo.PaintPrice AS p
    WHERE p.PaintID = sod.PaintID
      AND p.PackSizeID = sod.PackSizeID
      AND p.EffectiveFrom <= so.OrderDate
    ORDER BY
        p.EffectiveFrom DESC,
        p.PriceID DESC
) AS pp
ORDER BY
    sod.OrderID,
    sod.OrderDetailID;
GO

-- Query 2
SELECT
    pp.PaintID,
    pp.PaintName
FROM dbo.PaintProduct AS pp
INNER JOIN dbo.PaintColor AS pc
    ON pp.PaintID = pc.PaintID
GROUP BY
    pp.PaintID,
    pp.PaintName
HAVING COUNT(DISTINCT pc.ColorID) = (SELECT COUNT(*) FROM dbo.Color)
ORDER BY
    pp.PaintID;
GO

-- Query 3
SELECT
    pp.PaintID,
    pp.PaintName,
    c.CategoryName,
    bt.BaseTypeName,
    ft.FinishTypeName
FROM dbo.PaintProduct AS pp
INNER JOIN dbo.Category AS c
    ON pp.CategoryID = c.CategoryID
INNER JOIN dbo.BaseType AS bt
    ON pp.BaseTypeID = bt.BaseTypeID
INNER JOIN dbo.FinishType AS ft
    ON pp.FinishTypeID = ft.FinishTypeID
ORDER BY
    pp.PaintID;

-- Query 3 (Excluded products)
SELECT
    pp.PaintID,
    pp.PaintName,
    pp.CategoryID,
    pp.BaseTypeID,
    pp.FinishTypeID
FROM dbo.PaintProduct AS pp
WHERE pp.CategoryID IS NULL
   OR pp.BaseTypeID IS NULL
   OR pp.FinishTypeID IS NULL
ORDER BY
    pp.PaintID;
GO

-- Query 4
SELECT
    pp.PaintName,
    c.ColorName,
    c.ColorCode
FROM dbo.PaintProduct AS pp
INNER JOIN dbo.PaintColor AS pc
    ON pp.PaintID = pc.PaintID
INNER JOIN dbo.Color AS c
    ON pc.ColorID = c.ColorID
ORDER BY
    pp.PaintName,
    c.ColorName;
GO

-- Query 5
SELECT
    rm.MaterialID,
    rm.MaterialName,
    rm.Unit,
    v.VendorName,
    v.City,
    vm.Rate
FROM dbo.RawMaterial AS rm
LEFT JOIN dbo.VendorMaterial AS vm
    ON rm.MaterialID = vm.MaterialID
LEFT JOIN dbo.Vendor AS v
    ON vm.VendorID = v.VendorID
ORDER BY
    rm.MaterialID,
    v.VendorName;
GO

-- Query 6
SELECT
    pb.BatchID,
    pb.PaintID,
    pb.PlantID,
    pb.BatchDate,
    pb.QuantityProduced,
    pp.PriceID,
    pp.PackSizeID,
    pp.MRP,
    pp.EffectiveFrom
FROM dbo.ProductionBatch AS pb
INNER JOIN dbo.PaintPrice AS pp
    ON pb.PaintID = pp.PaintID
   AND pp.EffectiveFrom <= pb.BatchDate
ORDER BY
    pb.BatchID,
    pp.PackSizeID,
    pp.EffectiveFrom;
GO

-- Query 7
SELECT
    p.PaintID,
    p.PaintName,
    ps.PackSizeID,
    ps.SizeInLiters
FROM dbo.PaintProduct AS p
CROSS JOIN dbo.PackSize AS ps
LEFT JOIN dbo.PaintPrice AS pp
    ON p.PaintID = pp.PaintID
   AND ps.PackSizeID = pp.PackSizeID
WHERE pp.PriceID IS NULL
ORDER BY
    p.PaintID,
    ps.PackSizeID;
GO

-- Query 9
WITH InventoryAgg AS (
    SELECT
        PaintID,
        PackSizeID,
        SUM(Quantity) AS TotalInventoryQty
    FROM dbo.Inventory
    GROUP BY
        PaintID,
        PackSizeID
),
SalesAgg AS (
    SELECT
        PaintID,
        PackSizeID,
        SUM(Quantity) AS TotalSalesQty
    FROM dbo.SalesOrderDetails
    GROUP BY
        PaintID,
        PackSizeID
)
SELECT
    COALESCE(i.PaintID, s.PaintID) AS PaintID,
    COALESCE(i.PackSizeID, s.PackSizeID) AS PackSizeID,
    i.TotalInventoryQty,
    s.TotalSalesQty,
    CASE
        WHEN i.PaintID IS NOT NULL AND s.PaintID IS NOT NULL THEN 'Both'
        WHEN i.PaintID IS NOT NULL THEN 'Inventory Only'
        ELSE 'SalesOrderDetails Only'
    END AS PresenceStatus
FROM InventoryAgg AS i
FULL OUTER JOIN SalesAgg AS s
    ON i.PaintID = s.PaintID
   AND i.PackSizeID = s.PackSizeID
ORDER BY
    PaintID,
    PackSizeID;
GO

-- Query 10
SELECT
    d.DealerName,
    d.City,
    pp.PaintName,
    ps.SizeInLiters,
    so.OrderDate,
    sod.Quantity,
    sod.Price
FROM dbo.Dealer AS d
INNER JOIN dbo.SalesOrder AS so
    ON d.DealerID = so.DealerID
INNER JOIN dbo.SalesOrderDetails AS sod
    ON so.OrderID = sod.OrderID
INNER JOIN dbo.PaintProduct AS pp
    ON sod.PaintID = pp.PaintID
INNER JOIN dbo.Category AS c
    ON pp.CategoryID = c.CategoryID
INNER JOIN dbo.FinishType AS ft
    ON pp.FinishTypeID = ft.FinishTypeID
INNER JOIN dbo.PackSize AS ps
    ON sod.PackSizeID = ps.PackSizeID
WHERE c.CategoryName LIKE '%Exterior%'
  AND ft.FinishTypeName <> 'Matte'
ORDER BY
    so.OrderDate,
    d.DealerName,
    pp.PaintName;
GO

-- Query 11
SELECT
    pp.PaintID,
    pp.PaintName
FROM dbo.PaintProduct AS pp
WHERE EXISTS (
    SELECT 1
    FROM dbo.ProductionBatch AS pb
    WHERE pb.PaintID = pp.PaintID
)
  AND EXISTS (
    SELECT 1
    FROM dbo.PaintColor AS pc
    WHERE pc.PaintID = pp.PaintID
)
  AND NOT EXISTS (
    SELECT 1
    FROM dbo.Inventory AS inv
    WHERE inv.PaintID = pp.PaintID
)
ORDER BY
    pp.PaintID;
GO

-- Query 12
WITH OrderCounts AS (
    SELECT
        DealerID,
        COUNT(*) AS OrderCount
    FROM dbo.SalesOrder
    GROUP BY
        DealerID
)
SELECT
    d1.DealerName AS Dealer1Name,
    ISNULL(oc1.OrderCount, 0) AS Dealer1OrderCount,
    d2.DealerName AS Dealer2Name,
    ISNULL(oc2.OrderCount, 0) AS Dealer2OrderCount,
    d1.City
FROM dbo.Dealer AS d1
INNER JOIN dbo.Dealer AS d2
    ON d1.City = d2.City
   AND d1.DealerID < d2.DealerID
LEFT JOIN OrderCounts AS oc1
    ON d1.DealerID = oc1.DealerID
LEFT JOIN OrderCounts AS oc2
    ON d2.DealerID = oc2.DealerID
ORDER BY
    d1.City,
    d1.DealerName,
    d2.DealerName;
GO

-- Query 13
SELECT
    so.OrderID,
    pp.PaintName,
    so.OrderDate,
    pb.BatchDate,
    DATEDIFF(DAY, pb.BatchDate, so.OrderDate) AS DayGap
FROM dbo.SalesOrder AS so
INNER JOIN dbo.SalesOrderDetails AS sod
    ON so.OrderID = sod.OrderID
INNER JOIN dbo.PaintProduct AS pp
    ON sod.PaintID = pp.PaintID
INNER JOIN dbo.ProductionBatch AS pb
    ON pp.PaintID = pb.PaintID
   AND pb.BatchDate BETWEEN DATEADD(DAY, -30, so.OrderDate) AND so.OrderDate
ORDER BY
    so.OrderID,
    pp.PaintName,
    pb.BatchDate;
GO

-- Query 14
SELECT
    p.PaintID,
    p.PaintName,
    ps.PackSizeID,
    ps.SizeInLiters,
    MAX(pp.EffectiveFrom) AS LatestEffectiveFrom,
    CASE
        WHEN COUNT(pp.PriceID) > 0 THEN 'Valid Price Existed'
        ELSE 'No Valid Price'
    END AS PriceStatus
FROM dbo.PaintProduct AS p
CROSS JOIN dbo.PackSize AS ps
LEFT JOIN dbo.PaintPrice AS pp
    ON p.PaintID = pp.PaintID
   AND ps.PackSizeID = pp.PackSizeID
   AND pp.EffectiveFrom <= '2026-12-10'
GROUP BY
    p.PaintID,
    p.PaintName,
    ps.PackSizeID,
    ps.SizeInLiters
ORDER BY
    p.PaintID,
    ps.PackSizeID;
GO

-- Query 15
WITH RankedComplaints AS (
    SELECT
        d.DealerID,
        d.DealerName,
        d.City,
        so.OrderID,
        so.OrderDate,
        c.ComplaintID,
        c.ComplaintDate,
        c.IssueDescription,
        c.Status,
        ROW_NUMBER() OVER (
            PARTITION BY d.DealerID
            ORDER BY c.ComplaintDate DESC, c.ComplaintID DESC
        ) AS rn
    FROM dbo.Complaint AS c
    INNER JOIN dbo.SalesOrder AS so
        ON c.OrderID = so.OrderID
    INNER JOIN dbo.Dealer AS d
        ON so.DealerID = d.DealerID
)
SELECT
    DealerID,
    DealerName,
    City,
    OrderID,
    OrderDate,
    ComplaintID,
    ComplaintDate,
    IssueDescription,
    Status
FROM RankedComplaints
WHERE rn = 1
ORDER BY
    DealerID;
GO

-- Query 16
WITH OrderDetailTotals AS (
    SELECT
        OrderID,
        SUM(Quantity * Price) AS DetailTotal
    FROM dbo.SalesOrderDetails
    GROUP BY
        OrderID
)
SELECT
    COALESCE(so.OrderID, odt.OrderID) AS OrderID,
    so.TotalAmount AS HeaderTotal,
    odt.DetailTotal,
    CASE
        WHEN so.OrderID IS NULL THEN 'Missing Header'
        WHEN odt.OrderID IS NULL THEN 'Missing Details'
        ELSE 'Amount Discrepancy'
    END AS IssueType
FROM dbo.SalesOrder AS so
FULL OUTER JOIN OrderDetailTotals AS odt
    ON so.OrderID = odt.OrderID
WHERE so.OrderID IS NULL
   OR odt.OrderID IS NULL
   OR so.TotalAmount IS NULL
   OR odt.DetailTotal IS NULL
   OR ABS(so.TotalAmount - odt.DetailTotal) > 0.01
ORDER BY
    OrderID;
GO

-- Query 17
SELECT
    v.VendorID,
    v.VendorName,
    v.City,
    p.PlantID,
    p.PlantName,
    p.Location,
    rm.MaterialID,
    rm.MaterialName,
    rm.Unit,
    vm.Rate
FROM dbo.Vendor AS v
INNER JOIN dbo.Plant AS p
    ON v.City = p.Location
LEFT JOIN dbo.VendorMaterial AS vm
    ON v.VendorID = vm.VendorID
LEFT JOIN dbo.RawMaterial AS rm
    ON vm.MaterialID = rm.MaterialID
ORDER BY
    v.City,
    v.VendorID,
    p.PlantID,
    rm.MaterialID;
GO

--Join Complaint, SalesOrder, and Dealer so that for each Dealer who has at least one complaint, you return only their most recent complaint (ordered by ComplaintDate DESC, ComplaintID DESC).

select 
d.DealerID,c.ComplaintDate,
c.ComplaintID 
from 
dbo.Complaint as c 
inner join 
dbo.SalesOrder as s 
on c.OrderID = s.OrderID 
inner join 
dbo.Dealer as d 
on d.DealerID = s.DealerID 
where c.ComplaintDate IS NOT NULL 
order by 
c.ComplaintDate desc, c.ComplaintID desc

-- Find distinct SalesOrders (OrderID, OrderDate, DealerName, TotalAmount) that include at least one line item belonging to the 'Interior' category (CategoryName = 'Interior').

SELECT DISTINCT
    so.OrderID,
    so.OrderDate,
    d.DealerName,
    so.TotalAmount
FROM dbo.SalesOrder AS so
INNER JOIN dbo.Dealer AS d
    ON so.DealerID = d.DealerID
INNER JOIN dbo.SalesOrderDetails AS sod
    ON so.OrderID = sod.OrderID
INNER JOIN dbo.PaintProduct AS pp
    ON sod.PaintID = pp.PaintID
INNER JOIN dbo.Category AS c
    ON pp.CategoryID = c.CategoryID
WHERE c.CategoryName = 'Interior'
ORDER BY
    so.OrderID;


	--Q20

	SELECT 
	DISTINCT vm.MaterialID,
	MAX(v.VendorID) as vendorID , 
	COUNT(vm.MaterialID) as MaterialCount 
	FROM 
	dbo.Vendor as v 
	inner join 
	dbo.VendorMaterial as vm 
	on v.VendorID = vm.VendorID 
	GROUP BY vm.MaterialID 
	HAVING 
	COUNT(vm.MaterialID) >=2

	--Q21

WITH LatestPaintPrice AS (
    SELECT
        PaintID,
        PackSizeID,
        PriceID,
        MRP,
        EffectiveFrom,
        ROW_NUMBER() OVER (
            PARTITION BY PaintID, PackSizeID
            ORDER BY PriceID DESC
        ) AS rn
    FROM dbo.PaintPrice
)
SELECT
    sod.OrderDetailID,
    sod.OrderID,
    pp.PaintName,
    ps.SizeInLiters,
    sod.Quantity,
    sod.Price AS BilledPrice,
    lpp.PriceID AS LatestPriceID,
    lpp.MRP AS LatestMRP,
    sod.Price - lpp.MRP AS PriceDifference
FROM dbo.SalesOrderDetails AS sod
INNER JOIN dbo.PaintProduct AS pp
    ON sod.PaintID = pp.PaintID
INNER JOIN dbo.PackSize AS ps
    ON sod.PackSizeID = ps.PackSizeID
LEFT JOIN LatestPaintPrice AS lpp
    ON sod.PaintID = lpp.PaintID
   AND sod.PackSizeID = lpp.PackSizeID
   AND lpp.rn = 1
ORDER BY
    sod.OrderID,
    sod.OrderDetailID;


	--Q22
	SELECT
    prod.PaintID,
    prod.PaintName,
    p1.EffectiveFrom,
    p1.PackSizeID AS HigherPackSizeID,
    ps1.SizeInLiters AS HigherPackSizeLiters,
    p1.MRP AS HigherMRP,
    p2.PackSizeID AS LowerPackSizeID,
    ps2.SizeInLiters AS LowerPackSizeLiters,
    p2.MRP AS LowerMRP
FROM dbo.PaintPrice AS p1
INNER JOIN dbo.PaintPrice AS p2
    ON p1.PaintID = p2.PaintID
   AND p1.EffectiveFrom = p2.EffectiveFrom
   AND p1.PackSizeID <> p2.PackSizeID
   AND p1.MRP > p2.MRP
INNER JOIN dbo.PaintProduct AS prod
    ON p1.PaintID = prod.PaintID
INNER JOIN dbo.PackSize AS ps1
    ON p1.PackSizeID = ps1.PackSizeID
INNER JOIN dbo.PackSize AS ps2
    ON p2.PackSizeID = ps2.PackSizeID
ORDER BY
    prod.PaintID,
    p1.EffectiveFrom,
    p1.MRP DESC,
    p2.MRP DESC;
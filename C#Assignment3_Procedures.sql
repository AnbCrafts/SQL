-- ============================================================================
-- 1. Assignment3.usp_LogAnomalyReading
--    Logs malformed, unknown-meter, negative-delta, or high-variance readings.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_LogAnomalyReading
    @RunId               UNIQUEIDENTIFIER = NULL,
    @ExternalReadingId   VARCHAR(64)      = NULL,
    @MeterSerial         VARCHAR(50),
    @ReadingTimestampUtc DATETIME2(3)     = NULL,
    @PreviousValue       DECIMAL(18,4)    = NULL,
    @ReportedValue       DECIMAL(18,4)    = NULL,
    @VarianceDelta       DECIMAL(18,4)    = NULL,
    @AnomalyType         VARCHAR(40),
    @Reason              NVARCHAR(400),
    @RawPayload          NVARCHAR(MAX)    = NULL,
    @AnomalyId           BIGINT           = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF NULLIF(LTRIM(RTRIM(@MeterSerial)), '') IS NULL
            THROW 50001, N'MeterSerial is required to log an anomaly.', 1;

        IF NULLIF(LTRIM(RTRIM(@AnomalyType)), '') IS NULL
            THROW 50002, N'AnomalyType is required to log an anomaly.', 1;

        IF NULLIF(LTRIM(RTRIM(@Reason)), N'') IS NULL
            THROW 50003, N'Reason is required to log an anomaly.', 1;

        DECLARE @MeterId INT = NULL;
        SELECT @MeterId = MeterId
        FROM Assignment3.Meters
        WHERE MeterSerial = @MeterSerial;

        BEGIN TRANSACTION;

        -- Ensure parent RunId exists in ReconciliationAuditLog to satisfy FK if called mid-run
        IF @RunId IS NOT NULL
           AND NOT EXISTS (SELECT 1 FROM Assignment3.ReconciliationAuditLog WHERE RunId = @RunId)
        BEGIN
            INSERT INTO Assignment3.ReconciliationAuditLog (
                RunId, StartedAtUtc, RunStatus, ErrorMessage
            )
            VALUES (
                @RunId, SYSUTCDATETIME(), 'PARTIAL_SUCCESS', N'Run initialized during anomaly logging.'
            );
        END

        INSERT INTO Assignment3.MeterReadingAnomalies (
            RunId, ExternalReadingId, MeterId, MeterSerial, ReadingTimestampUtc,
            PreviousValue, ReportedValue, VarianceDelta, AnomalyType, Reason, RawPayload
        )
        VALUES (
            @RunId, @ExternalReadingId, @MeterId, @MeterSerial, @ReadingTimestampUtc,
            @PreviousValue, @ReportedValue, @VarianceDelta, @AnomalyType, @Reason, @RawPayload
        );

        SET @AnomalyId = SCOPE_IDENTITY();

        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 2. Assignment3.usp_UpsertMeterReading
--    Idempotent reading ingestion: checks unknown meter, negative values,
--    and duplicates before inserting into Assignment3.MeterReadings.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_UpsertMeterReading
    @RunId               UNIQUEIDENTIFIER = NULL,
    @ExternalReadingId   VARCHAR(64),
    @MeterSerial         VARCHAR(50),
    @BatchCursor         VARCHAR(100)     = NULL,
    @ReadingTimestampUtc DATETIME2(3),
    @CurrentValue        DECIMAL(18,4),
    @RawPayload          NVARCHAR(MAX)    = NULL,
    @ReadingId           BIGINT           = NULL OUTPUT,
    @ProcessStatus       VARCHAR(30)      = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF NULLIF(LTRIM(RTRIM(@ExternalReadingId)), '') IS NULL
            THROW 50010, N'ExternalReadingId cannot be null or empty.', 1;

        IF NULLIF(LTRIM(RTRIM(@MeterSerial)), '') IS NULL
            THROW 50011, N'MeterSerial cannot be null or empty.', 1;

        DECLARE @MeterId INT = NULL;
        DECLARE @AnomalyId BIGINT = NULL;

        SELECT @MeterId = MeterId
        FROM Assignment3.Meters
        WHERE MeterSerial = @MeterSerial;

        -- Unknown meter serial: log to anomalies without crashing the batch
        IF @MeterId IS NULL
        BEGIN
            DECLARE @UnknownReason NVARCHAR(400) =
                CONCAT(N'Unknown MeterSerial "', @MeterSerial, N'" not found in Assignment3.Meters.');

            EXEC Assignment3.usp_LogAnomalyReading
                @RunId               = @RunId,
                @ExternalReadingId   = @ExternalReadingId,
                @MeterSerial         = @MeterSerial,
                @ReadingTimestampUtc = @ReadingTimestampUtc,
                @ReportedValue       = @CurrentValue,
                @AnomalyType         = 'UNKNOWN_METER',
                @Reason              = @UnknownReason,
                @RawPayload          = @RawPayload,
                @AnomalyId           = @AnomalyId OUTPUT;

            SET @ReadingId = NULL;
            SET @ProcessStatus = 'UNKNOWN_METER';
            RETURN 0;
        END

        -- Negative meter reading value violates CK_MeterReadings_CurrentValue: log as anomaly
        IF @CurrentValue < 0
        BEGIN
            DECLARE @NegValReason NVARCHAR(400) =
                CONCAT(N'Reported CurrentValue (', CONVERT(NVARCHAR(30), @CurrentValue), N') cannot be negative.');

            EXEC Assignment3.usp_LogAnomalyReading
                @RunId               = @RunId,
                @ExternalReadingId   = @ExternalReadingId,
                @MeterSerial         = @MeterSerial,
                @ReadingTimestampUtc = @ReadingTimestampUtc,
                @ReportedValue       = @CurrentValue,
                @AnomalyType         = 'MALFORMED_PAYLOAD',
                @Reason              = @NegValReason,
                @RawPayload          = @RawPayload,
                @AnomalyId           = @AnomalyId OUTPUT;

            SET @ReadingId = NULL;
            SET @ProcessStatus = 'ANOMALOUS';
            RETURN 0;
        END

        BEGIN TRANSACTION;

        -- Idempotency check by ExternalReadingId or (MeterId, ReadingTimestampUtc)
        SELECT @ReadingId = ReadingId
        FROM Assignment3.MeterReadings
        WHERE ExternalReadingId = @ExternalReadingId
           OR (MeterId = @MeterId AND ReadingTimestampUtc = @ReadingTimestampUtc);

        IF @ReadingId IS NOT NULL
        BEGIN
            SET @ProcessStatus = 'DUPLICATE';
            COMMIT TRANSACTION;
            RETURN 0;
        END

        INSERT INTO Assignment3.MeterReadings (
            ExternalReadingId, MeterId, BatchCursor, ReadingTimestampUtc, CurrentValue
        )
        VALUES (
            @ExternalReadingId, @MeterId, @BatchCursor, @ReadingTimestampUtc, @CurrentValue
        );

        SET @ReadingId = SCOPE_IDENTITY();
        SET @ProcessStatus = 'INSERTED';

        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 3. Assignment3.usp_CalculateConsumptionDelta
--    Computes delta vs prior reading, flags negative/high-variance anomalies,
--    applies active TariffSlab billing, and updates MeterReadings.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_CalculateConsumptionDelta
    @ReadingId             BIGINT,
    @RunId                 UNIQUEIDENTIFIER = NULL,
    @HighVarianceThreshold DECIMAL(18,4)    = 5000.0000,
    @ConsumptionDelta      DECIMAL(18,4)    = NULL OUTPUT,
    @BilledAmount          DECIMAL(18,2)    = NULL OUTPUT,
    @IsAnomalous           BIT              = 0    OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        DECLARE @MeterId             INT;
        DECLARE @MeterSerial         VARCHAR(50);
        DECLARE @ConsumerCategory    VARCHAR(30);
        DECLARE @ExternalReadingId   VARCHAR(64);
        DECLARE @ReadingTimestampUtc DATETIME2(3);
        DECLARE @CurrentValue        DECIMAL(18,4);
        DECLARE @PreviousValue       DECIMAL(18,4) = NULL;
        DECLARE @TariffSlabId        INT           = NULL;
        DECLARE @RatePerUnit         DECIMAL(18,4) = 0;
        DECLARE @FixedCharge         DECIMAL(18,2) = 0;
        DECLARE @AnomalyId           BIGINT        = NULL;

        SELECT
            @MeterId             = r.MeterId,
            @MeterSerial         = m.MeterSerial,
            @ConsumerCategory    = c.Category,
            @ExternalReadingId   = r.ExternalReadingId,
            @ReadingTimestampUtc = r.ReadingTimestampUtc,
            @CurrentValue        = r.CurrentValue
        FROM Assignment3.MeterReadings r
        INNER JOIN Assignment3.Meters m    ON m.MeterId = r.MeterId
        INNER JOIN Assignment3.Consumers c ON c.ConsumerId = m.ConsumerId
        WHERE r.ReadingId = @ReadingId;

        IF @MeterId IS NULL
            THROW 50020, N'MeterReading record not found for the specified ReadingId.', 1;

        -- Find immediately preceding reading for this meter
        SELECT TOP (1)
            @PreviousValue = r.CurrentValue
        FROM Assignment3.MeterReadings r
        WHERE r.MeterId = @MeterId
          AND r.ReadingId <> @ReadingId
          AND r.ReadingTimestampUtc < @ReadingTimestampUtc
        ORDER BY r.ReadingTimestampUtc DESC, r.ReadingId DESC;

        SET @PreviousValue = ISNULL(@PreviousValue, 0.0000);
        SET @ConsumptionDelta = @CurrentValue - @PreviousValue;
        SET @IsAnomalous = 0;
        SET @BilledAmount = 0.00;

        BEGIN TRANSACTION;

        IF @ConsumptionDelta < 0
        BEGIN
            SET @IsAnomalous = 1;
            SET @BilledAmount = 0.00;
            SET @TariffSlabId = NULL;

            DECLARE @NegDeltaReason NVARCHAR(400) = CONCAT(
                N'Negative consumption delta (', CONVERT(NVARCHAR(30), @ConsumptionDelta),
                N'): Current=', CONVERT(NVARCHAR(30), @CurrentValue),
                N', Previous=', CONVERT(NVARCHAR(30), @PreviousValue)
            );

            EXEC Assignment3.usp_LogAnomalyReading
                @RunId               = @RunId,
                @ExternalReadingId   = @ExternalReadingId,
                @MeterSerial         = @MeterSerial,
                @ReadingTimestampUtc = @ReadingTimestampUtc,
                @PreviousValue       = @PreviousValue,
                @ReportedValue       = @CurrentValue,
                @VarianceDelta       = @ConsumptionDelta,
                @AnomalyType         = 'NEGATIVE_DELTA',
                @Reason              = @NegDeltaReason,
                @AnomalyId           = @AnomalyId OUTPUT;
        END
        ELSE
        BEGIN
            -- Match active TariffSlab for consumer category and consumption range
            SELECT TOP (1)
                @TariffSlabId = t.TariffSlabId,
                @RatePerUnit  = t.RatePerUnit,
                @FixedCharge  = t.FixedCharge
            FROM Assignment3.TariffSlabs t
            WHERE t.ConsumerCategory = @ConsumerCategory
              AND t.IsActive = 1
              AND t.EffectiveFrom <= @ReadingTimestampUtc
              AND (t.EffectiveTo IS NULL OR t.EffectiveTo >= @ReadingTimestampUtc)
              AND @ConsumptionDelta >= t.MinUnits
              AND (t.MaxUnits IS NULL OR @ConsumptionDelta < t.MaxUnits)
            ORDER BY t.MinUnits DESC;

            IF @TariffSlabId IS NULL
                THROW 50021, N'No active TariffSlab found matching the consumer category and consumption units.', 1;

            SET @BilledAmount = ROUND((@ConsumptionDelta * @RatePerUnit) + @FixedCharge, 2);

            IF @ConsumptionDelta > @HighVarianceThreshold
            BEGIN
                SET @IsAnomalous = 1;
                DECLARE @HighVarReason NVARCHAR(400) = CONCAT(
                    N'High consumption variance detected (', CONVERT(NVARCHAR(30), @ConsumptionDelta),
                    N' units exceeds threshold ', CONVERT(NVARCHAR(30), @HighVarianceThreshold), N').'
                );

                EXEC Assignment3.usp_LogAnomalyReading
                    @RunId               = @RunId,
                    @ExternalReadingId   = @ExternalReadingId,
                    @MeterSerial         = @MeterSerial,
                    @ReadingTimestampUtc = @ReadingTimestampUtc,
                    @PreviousValue       = @PreviousValue,
                    @ReportedValue       = @CurrentValue,
                    @VarianceDelta       = @ConsumptionDelta,
                    @AnomalyType         = 'HIGH_VARIANCE',
                    @Reason              = @HighVarReason,
                    @AnomalyId           = @AnomalyId OUTPUT;
            END
        END

        UPDATE Assignment3.MeterReadings
        SET
            PreviousValue    = @PreviousValue,
            ConsumptionDelta = @ConsumptionDelta,
            BilledAmount     = @BilledAmount,
            TariffSlabId     = @TariffSlabId,
            IsAnomalous      = @IsAnomalous
        WHERE ReadingId = @ReadingId;

        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 4. Assignment3.usp_LogReconciliationRun
--    Upserts the batch/sync run summary in Assignment3.ReconciliationAuditLog.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_LogReconciliationRun
    @RunId          UNIQUEIDENTIFIER,
    @FeederId       VARCHAR(30)   = NULL,
    @BatchCursor    VARCHAR(100)  = NULL,
    @StartedAtUtc   DATETIME2(3),
    @TotalFetched   INT,
    @InsertedCount  INT,
    @DuplicateCount INT,
    @AnomalyCount   INT,
    @FailedCount    INT,
    @RunStatus      VARCHAR(20),
    @ErrorMessage   NVARCHAR(MAX) = NULL,
    @AuditId        BIGINT        = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF @RunStatus NOT IN ('SUCCESS', 'PARTIAL_SUCCESS', 'FAILED')
            THROW 50030, N'Invalid RunStatus. Allowed values: SUCCESS, PARTIAL_SUCCESS, FAILED.', 1;

        BEGIN TRANSACTION;

        IF EXISTS (SELECT 1 FROM Assignment3.ReconciliationAuditLog WHERE RunId = @RunId)
        BEGIN
            UPDATE Assignment3.ReconciliationAuditLog
            SET
                FeederId       = @FeederId,
                BatchCursor    = @BatchCursor,
                StartedAtUtc   = @StartedAtUtc,
                CompletedAtUtc = SYSUTCDATETIME(),
                TotalFetched   = @TotalFetched,
                InsertedCount  = @InsertedCount,
                DuplicateCount = @DuplicateCount,
                AnomalyCount   = @AnomalyCount,
                FailedCount    = @FailedCount,
                RunStatus      = @RunStatus,
                ErrorMessage   = @ErrorMessage
            WHERE RunId = @RunId;

            SELECT @AuditId = AuditId
            FROM Assignment3.ReconciliationAuditLog
            WHERE RunId = @RunId;
        END
        ELSE
        BEGIN
            INSERT INTO Assignment3.ReconciliationAuditLog (
                RunId, FeederId, BatchCursor, StartedAtUtc, CompletedAtUtc,
                TotalFetched, InsertedCount, DuplicateCount, AnomalyCount, FailedCount,
                RunStatus, ErrorMessage
            )
            VALUES (
                @RunId, @FeederId, @BatchCursor, @StartedAtUtc, SYSUTCDATETIME(),
                @TotalFetched, @InsertedCount, @DuplicateCount, @AnomalyCount, @FailedCount,
                @RunStatus, @ErrorMessage
            );

            SET @AuditId = SCOPE_IDENTITY();
        END

        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 5. Assignment3.usp_GetAnomalousReadings
--    Queries anomalous/rejected readings for console inspection and export.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_GetAnomalousReadings
    @FromUtc        DATETIME2(3)  = NULL,
    @ToUtc          DATETIME2(3)  = NULL,
    @AnomalyType    VARCHAR(40)   = NULL,
    @MinAbsVariance DECIMAL(18,4) = NULL
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        SELECT
            a.AnomalyId,
            a.RunId,
            a.ExternalReadingId,
            a.MeterSerial,
            m.FeederId,
            c.AccountNumber,
            c.FullName AS ConsumerName,
            a.ReadingTimestampUtc,
            a.PreviousValue,
            a.ReportedValue,
            a.VarianceDelta,
            a.AnomalyType,
            a.Reason,
            a.LoggedAtUtc
        FROM Assignment3.MeterReadingAnomalies a
        LEFT JOIN Assignment3.Meters m    ON m.MeterId = a.MeterId
        LEFT JOIN Assignment3.Consumers c ON c.ConsumerId = m.ConsumerId
        WHERE (@FromUtc IS NULL OR a.LoggedAtUtc >= @FromUtc)
          AND (@ToUtc IS NULL OR a.LoggedAtUtc <= @ToUtc)
          AND (@AnomalyType IS NULL OR a.AnomalyType = @AnomalyType)
          AND (@MinAbsVariance IS NULL OR ABS(ISNULL(a.VarianceDelta, 0)) >= @MinAbsVariance)
        ORDER BY a.LoggedAtUtc DESC, a.AnomalyId DESC;

        RETURN 0;
    END TRY
    BEGIN CATCH
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 6. Assignment3.usp_UpsertTariffSlab
--    MERGE-based upsert for tariff updates pulled from /api/v1/tariff-updates.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_UpsertTariffSlab
    @SlabCode         VARCHAR(30),
    @ConsumerCategory VARCHAR(30),
    @MinUnits         DECIMAL(18,4),
    @MaxUnits         DECIMAL(18,4) = NULL,
    @RatePerUnit      DECIMAL(18,4),
    @FixedCharge      DECIMAL(18,2) = 0.00,
    @EffectiveFrom    DATETIME2(3),
    @EffectiveTo      DATETIME2(3)  = NULL,
    @IsActive         BIT           = 1,
    @TariffSlabId     INT           = NULL OUTPUT,
    @ActionTaken      VARCHAR(20)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF NULLIF(LTRIM(RTRIM(@SlabCode)), '') IS NULL
            THROW 50040, N'SlabCode is required.', 1;

        IF @MinUnits < 0 OR (@MaxUnits IS NOT NULL AND @MaxUnits <= @MinUnits)
            THROW 50041, N'Invalid unit bounds: MinUnits must be >= 0 and MaxUnits must exceed MinUnits.', 1;

        IF @RatePerUnit < 0
            THROW 50042, N'RatePerUnit cannot be negative.', 1;

        DECLARE @MergeOutput TABLE (ActionType VARCHAR(20), TariffSlabId INT);

        BEGIN TRANSACTION;

        MERGE Assignment3.TariffSlabs AS target
        USING (
            SELECT @SlabCode AS SlabCode, @EffectiveFrom AS EffectiveFrom
        ) AS src
        ON (target.SlabCode = src.SlabCode AND target.EffectiveFrom = src.EffectiveFrom)
        WHEN MATCHED THEN
            UPDATE SET
                ConsumerCategory = @ConsumerCategory,
                MinUnits         = @MinUnits,
                MaxUnits         = @MaxUnits,
                RatePerUnit      = @RatePerUnit,
                FixedCharge      = @FixedCharge,
                EffectiveTo      = @EffectiveTo,
                IsActive         = @IsActive,
                UpdatedAtUtc     = SYSUTCDATETIME()
        WHEN NOT MATCHED THEN
            INSERT (
                SlabCode, ConsumerCategory, MinUnits, MaxUnits, RatePerUnit,
                FixedCharge, EffectiveFrom, EffectiveTo, IsActive
            )
            VALUES (
                @SlabCode, @ConsumerCategory, @MinUnits, @MaxUnits, @RatePerUnit,
                @FixedCharge, @EffectiveFrom, @EffectiveTo, @IsActive
            )
        OUTPUT $action, inserted.TariffSlabId INTO @MergeOutput (ActionType, TariffSlabId);

        SELECT TOP (1)
            @ActionTaken  = ActionType,
            @TariffSlabId = TariffSlabId
        FROM @MergeOutput;

        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 7. Assignment3.usp_UpsertDispatchAlert
--    MERGE-based upsert for outage/dispatch tickets from /api/v1/dispatch-alerts.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_UpsertDispatchAlert
    @ExternalTicketId VARCHAR(64),
    @FeederId         VARCHAR(30),
    @MeterSerial      VARCHAR(50)   = NULL,
    @AlertType        VARCHAR(40),
    @Severity         VARCHAR(20),
    @Description      NVARCHAR(500) = NULL,
    @Status           VARCHAR(20)   = 'OPEN',
    @ReportedAtUtc    DATETIME2(3),
    @DispatchAlertId  BIGINT        = NULL OUTPUT,
    @ActionTaken      VARCHAR(20)   = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    BEGIN TRY
        IF NULLIF(LTRIM(RTRIM(@ExternalTicketId)), '') IS NULL
            THROW 50050, N'ExternalTicketId is required.', 1;

        IF @Severity NOT IN ('LOW', 'MEDIUM', 'HIGH', 'CRITICAL')
            THROW 50051, N'Invalid Severity. Allowed values: LOW, MEDIUM, HIGH, CRITICAL.', 1;

        DECLARE @MeterId INT = NULL;
        IF NULLIF(LTRIM(RTRIM(@MeterSerial)), '') IS NOT NULL
        BEGIN
            SELECT @MeterId = MeterId
            FROM Assignment3.Meters
            WHERE MeterSerial = @MeterSerial;
        END

        DECLARE @MergeOutput TABLE (ActionType VARCHAR(20), DispatchAlertId BIGINT);

        BEGIN TRANSACTION;

        MERGE Assignment3.DispatchAlerts AS target
        USING (
            SELECT @ExternalTicketId AS ExternalTicketId
        ) AS src
        ON (target.ExternalTicketId = src.ExternalTicketId)
        WHEN MATCHED THEN
            UPDATE SET
                FeederId      = @FeederId,
                MeterId       = @MeterId,
                AlertType     = @AlertType,
                Severity      = @Severity,
                Description   = @Description,
                Status        = @Status,
                ReportedAtUtc = @ReportedAtUtc,
                SyncedAtUtc   = SYSUTCDATETIME()
        WHEN NOT MATCHED THEN
            INSERT (
                ExternalTicketId, FeederId, MeterId, AlertType,
                Severity, Description, Status, ReportedAtUtc
            )
            VALUES (
                @ExternalTicketId, @FeederId, @MeterId, @AlertType,
                @Severity, @Description, @Status, @ReportedAtUtc
            )
        OUTPUT $action, inserted.DispatchAlertId INTO @MergeOutput (ActionType, DispatchAlertId);

        SELECT TOP (1)
            @ActionTaken     = ActionType,
            @DispatchAlertId = DispatchAlertId
        FROM @MergeOutput;

        COMMIT TRANSACTION;
        RETURN 0;
    END TRY
    BEGIN CATCH
        IF XACT_STATE() <> 0
            ROLLBACK TRANSACTION;
        THROW;
    END CATCH
END;
GO

-- ============================================================================
-- 8. Assignment3.usp_GetReconciliationSummary
--    Returns batch reconciliation run summaries for console reporting/export.
-- ============================================================================
CREATE OR ALTER PROCEDURE Assignment3.usp_GetReconciliationSummary
    @RunId    UNIQUEIDENTIFIER = NULL,
    @FeederId VARCHAR(30)      = NULL,
    @TopN     INT              = 20
AS
BEGIN
    SET NOCOUNT ON;

    BEGIN TRY
        IF @TopN IS NULL OR @TopN <= 0
            SET @TopN = 20;

        SELECT TOP (@TopN)
            AuditId,
            RunId,
            FeederId,
            BatchCursor,
            StartedAtUtc,
            CompletedAtUtc,
            TotalFetched,
            InsertedCount,
            DuplicateCount,
            AnomalyCount,
            FailedCount,
            RunStatus,
            ErrorMessage
        FROM Assignment3.ReconciliationAuditLog
        WHERE (@RunId IS NULL OR RunId = @RunId)
          AND (@FeederId IS NULL OR FeederId = @FeederId)
        ORDER BY CompletedAtUtc DESC, AuditId DESC;

        RETURN 0;
    END TRY
    BEGIN CATCH
        THROW;
    END CATCH
END;
GO


--Execution of the procedures 

SET NOCOUNT ON;

DECLARE @RunId            UNIQUEIDENTIFIER = NEWID();
DECLARE @StartedAtUtc     DATETIME2(3)     = SYSUTCDATETIME();
DECLARE @ReturnCode       INT;

-- Output holders
DECLARE @TariffSlabId     INT;
DECLARE @TariffAction     VARCHAR(20);
DECLARE @DispatchAlertId  BIGINT;
DECLARE @DispatchAction   VARCHAR(20);
DECLARE @ReadingId        BIGINT;
DECLARE @ProcessStatus    VARCHAR(30);
DECLARE @ConsumptionDelta DECIMAL(18,4);
DECLARE @BilledAmount     DECIMAL(18,2);
DECLARE @IsAnomalous      BIT;
DECLARE @AnomalyId        BIGINT;
DECLARE @AuditId          BIGINT;

-- =========================================================
-- 1. Execute Assignment3.usp_UpsertTariffSlab
-- =========================================================
EXEC @ReturnCode = Assignment3.usp_UpsertTariffSlab
    @SlabCode         = 'IND-T1',
    @ConsumerCategory = 'INDUSTRIAL',
    @MinUnits         = 0.0000,
    @MaxUnits         = NULL,
    @RatePerUnit      = 10.5000,
    @FixedCharge      = 350.00,
    @EffectiveFrom    = '2026-01-01T00:00:00',
    @EffectiveTo      = NULL,
    @IsActive         = 1,
    @TariffSlabId     = @TariffSlabId OUTPUT,
    @ActionTaken      = @TariffAction OUTPUT;

-- =========================================================
-- 2. Execute Assignment3.usp_UpsertDispatchAlert
-- =========================================================
EXEC @ReturnCode = Assignment3.usp_UpsertDispatchAlert
    @ExternalTicketId = 'TKT-5003',
    @FeederId         = 'FDR-01',
    @MeterSerial      = 'MTR-9001',
    @AlertType        = 'VOLTAGE_DROP',
    @Severity         = 'MEDIUM',
    @Description      = N'Voltage sag observed during peak evening load.',
    @Status           = 'OPEN',
    @ReportedAtUtc    = '2026-11-25T12:00:00',
    @DispatchAlertId  = @DispatchAlertId OUTPUT,
    @ActionTaken      = @DispatchAction OUTPUT;

-- =========================================================
-- 3. Execute Assignment3.usp_UpsertMeterReading
-- =========================================================
EXEC @ReturnCode = Assignment3.usp_UpsertMeterReading
    @RunId               = @RunId,
    @ExternalReadingId   = 'EXT-RD-TEST-001',
    @MeterSerial         = 'MTR-9001',
    @BatchCursor         = 'CUR-20261126-01',
    @ReadingTimestampUtc = '2026-11-26T00:00:00',
    @CurrentValue        = 1525.0000,
    @RawPayload          = N'{"externalReadingId":"EXT-RD-TEST-001","meterSerial":"MTR-9001","currentValue":1525.0}',
    @ReadingId           = @ReadingId OUTPUT,
    @ProcessStatus       = @ProcessStatus OUTPUT;

-- =========================================================
-- 4. Execute Assignment3.usp_CalculateConsumptionDelta
-- =========================================================
IF @ReadingId IS NOT NULL
BEGIN
    EXEC @ReturnCode = Assignment3.usp_CalculateConsumptionDelta
        @ReadingId             = @ReadingId,
        @RunId                 = @RunId,
        @HighVarianceThreshold = 5000.0000,
        @ConsumptionDelta      = @ConsumptionDelta OUTPUT,
        @BilledAmount          = @BilledAmount OUTPUT,
        @IsAnomalous           = @IsAnomalous OUTPUT;
END

-- =========================================================
-- 5. Execute Assignment3.usp_LogAnomalyReading
-- =========================================================
EXEC @ReturnCode = Assignment3.usp_LogAnomalyReading
    @RunId               = @RunId,
    @ExternalReadingId   = 'EXT-RD-TEST-BAD',
    @MeterSerial         = 'MTR-9002',
    @ReadingTimestampUtc = '2026-11-26T00:00:00',
    @PreviousValue       = 565.5000,
    @ReportedValue       = -12.0000,
    @VarianceDelta       = -577.5000,
    @AnomalyType         = 'MALFORMED_PAYLOAD',
    @Reason              = N'Simulated invalid negative reading rejected during DTO validation.',
    @RawPayload          = N'{"externalReadingId":"EXT-RD-TEST-BAD","meterSerial":"MTR-9002","currentValue":-12.0}',
    @AnomalyId           = @AnomalyId OUTPUT;

-- =========================================================
-- 6. Execute Assignment3.usp_LogReconciliationRun
-- =========================================================
EXEC @ReturnCode = Assignment3.usp_LogReconciliationRun
    @RunId          = @RunId,
    @FeederId       = 'FDR-01',
    @BatchCursor    = 'CUR-20261126-01',
    @StartedAtUtc   = @StartedAtUtc,
    @TotalFetched   = 2,
    @InsertedCount  = 1,
    @DuplicateCount = 0,
    @AnomalyCount   = 1,
    @FailedCount    = 0,
    @RunStatus      = 'PARTIAL_SUCCESS',
    @ErrorMessage   = N'1 valid reading billed; 1 malformed payload logged.',
    @AuditId        = @AuditId OUTPUT;

-- Display captured OUTPUT values
SELECT
    @RunId            AS RunId,
    @TariffSlabId     AS TariffSlabId,
    @TariffAction     AS TariffAction,
    @DispatchAlertId  AS DispatchAlertId,
    @DispatchAction   AS DispatchAction,
    @ReadingId        AS ReadingId,
    @ProcessStatus    AS ReadingStatus,
    @ConsumptionDelta AS ConsumptionDelta,
    @BilledAmount     AS BilledAmount,
    @IsAnomalous      AS IsAnomalous,
    @AnomalyId        AS LoggedAnomalyId,
    @AuditId          AS AuditLogId;

-- =========================================================
-- 7. Execute Assignment3.usp_GetAnomalousReadings
-- =========================================================
EXEC Assignment3.usp_GetAnomalousReadings
    @FromUtc        = NULL,
    @ToUtc          = NULL,
    @AnomalyType    = NULL,
    @MinAbsVariance = NULL;

-- =========================================================
-- 8. Execute Assignment3.usp_GetReconciliationSummary
-- =========================================================
EXEC Assignment3.usp_GetReconciliationSummary
    @RunId    = NULL,
    @FeederId = NULL,
    @TopN     = 10;
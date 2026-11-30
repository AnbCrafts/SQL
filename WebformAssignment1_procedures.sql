-- ============================================================================
-- VaultPulse WebForms - Stored Procedures (with RBAC & Customer Scoping)
-- Schema: WebFormAssignment
-- ============================================================================

-- ============================================================================
-- 1. usp_ProcessTransaction
--    Write operation: allowed only for 'BankEmployee'.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_ProcessTransaction
    @AccountId          INT,
    @TargetAccountId    INT             = NULL,
    @TxnType            VARCHAR(20),
    @Amount             DECIMAL(18, 2),
    @Remarks            NVARCHAR(250)   = NULL,
    @PerformedByRole    VARCHAR(20)     = 'BankEmployee',
    @StatusCode         INT             OUTPUT,
    @StatusMessage      NVARCHAR(250)   OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @SourceType         VARCHAR(20),
            @SourceStatus       VARCHAR(20),
            @SourceBalance      DECIMAL(18, 2),
            @DailyLimit         DECIMAL(18, 2),
            @WithdrawnToday     DECIMAL(18, 2),
            @NewSourceBalance   DECIMAL(18, 2),
            @TargetStatus       VARCHAR(20),
            @TargetBalance      DECIMAL(18, 2),
            @NewTargetBalance   DECIMAL(18, 2),
            @MinBalance         DECIMAL(18, 2),
            @ApprovalStatus     VARCHAR(20),
            @ReferenceNo        VARCHAR(30);

    IF @PerformedByRole IS NULL OR @PerformedByRole <> 'BankEmployee'
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Access denied: Only BankEmployee role is permitted to process transactions.';
        RETURN;
    END

    IF @TxnType NOT IN ('Deposit', 'Withdrawal', 'Transfer')
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Invalid transaction type. Allowed: Deposit, Withdrawal, Transfer.';
        RETURN;
    END

    IF @Amount IS NULL OR @Amount <= 0
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Transaction amount must be greater than zero.';
        RETURN;
    END

    IF @TxnType = 'Transfer'
    BEGIN
        IF @TargetAccountId IS NULL
        BEGIN
            SET @StatusCode = -1;
            SET @StatusMessage = N'Target account is required for a Transfer.';
            RETURN;
        END

        IF @TargetAccountId = @AccountId
        BEGIN
            SET @StatusCode = -1;
            SET @StatusMessage = N'Self-transfer is not allowed. Source and target accounts must differ.';
            RETURN;
        END
    END
    ELSE
    BEGIN
        SET @TargetAccountId = NULL;
    END

    BEGIN TRY
        BEGIN TRANSACTION;

        IF @TxnType = 'Transfer' AND @TargetAccountId < @AccountId
        BEGIN
            SELECT @TargetStatus = AccountStatus, @TargetBalance = Balance
            FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
            WHERE AccountId = @TargetAccountId;

            SELECT @SourceType = AccountType, @SourceStatus = AccountStatus,
                   @SourceBalance = Balance, @DailyLimit = DailyWithdrawalLimit
            FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
            WHERE AccountId = @AccountId;
        END
        ELSE
        BEGIN
            SELECT @SourceType = AccountType, @SourceStatus = AccountStatus,
                   @SourceBalance = Balance, @DailyLimit = DailyWithdrawalLimit
            FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
            WHERE AccountId = @AccountId;

            IF @TxnType = 'Transfer'
            BEGIN
                SELECT @TargetStatus = AccountStatus, @TargetBalance = Balance
                FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                WHERE AccountId = @TargetAccountId;
            END
        END

        IF @SourceStatus IS NULL
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Source account not found.';
            RETURN;
        END

        IF @SourceStatus <> 'Active'
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Source account is ' + @SourceStatus + N'. Only Active accounts can transact.';
            RETURN;
        END

        IF @TxnType = 'Transfer'
        BEGIN
            IF @TargetStatus IS NULL
            BEGIN
                ROLLBACK TRANSACTION;
                SET @StatusCode = -1;
                SET @StatusMessage = N'Target account not found.';
                RETURN;
            END

            IF @TargetStatus <> 'Active'
            BEGIN
                ROLLBACK TRANSACTION;
                SET @StatusCode = -1;
                SET @StatusMessage = N'Target account is ' + @TargetStatus + N'. Transfers require an Active target account.';
                RETURN;
            END
        END

        IF @TxnType IN ('Withdrawal', 'Transfer')
        BEGIN
            SET @MinBalance = CASE WHEN @SourceType = 'Savings' THEN 1000.00 ELSE 0.00 END;
            SET @NewSourceBalance = @SourceBalance - @Amount;

            IF @NewSourceBalance < @MinBalance
            BEGIN
                ROLLBACK TRANSACTION;
                SET @StatusCode = -1;
                SET @StatusMessage = CASE
                    WHEN @SourceType = 'Savings'
                        THEN N'Insufficient funds. Savings accounts must maintain a minimum balance of ₹1,000.00.'
                    ELSE N'Insufficient funds. Overdraft is not permitted.'
                END;
                RETURN;
            END

            IF @TxnType = 'Withdrawal'
            BEGIN
                SELECT @WithdrawnToday = ISNULL(SUM(Amount), 0.00)
                FROM WebFormAssignment.Transactions WITH (HOLDLOCK)
                WHERE AccountId = @AccountId
                  AND TxnType = 'Withdrawal'
                  AND ApprovalStatus <> 'Reversed'
                  AND TxnDate >= CAST(SYSDATETIME() AS DATE);

                IF (@WithdrawnToday + @Amount) > @DailyLimit
                BEGIN
                    ROLLBACK TRANSACTION;
                    SET @StatusCode = -1;
                    SET @StatusMessage = N'Daily withdrawal limit exceeded. Remaining limit today: ₹'
                        + CONVERT(NVARCHAR(30), CAST(@DailyLimit - @WithdrawnToday AS DECIMAL(18, 2)));
                    RETURN;
                END
            END
        END
        ELSE
        BEGIN
            SET @NewSourceBalance = @SourceBalance + @Amount;
        END

        UPDATE WebFormAssignment.Accounts
        SET Balance = @NewSourceBalance
        WHERE AccountId = @AccountId;

        IF @TxnType = 'Transfer'
        BEGIN
            SET @NewTargetBalance = @TargetBalance + @Amount;

            UPDATE WebFormAssignment.Accounts
            SET Balance = @NewTargetBalance
            WHERE AccountId = @TargetAccountId;
        END

        SET @ApprovalStatus = CASE WHEN @Amount > 50000.00 THEN 'Flagged' ELSE 'Posted' END;

        SET @ReferenceNo = 'TXN-'
            + CONVERT(VARCHAR(8), SYSDATETIME(), 112)
            + '-'
            + UPPER(LEFT(REPLACE(CONVERT(VARCHAR(36), NEWID()), '-', ''), 8));

        INSERT INTO WebFormAssignment.Transactions
            (ReferenceNo, AccountId, TargetAccountId, TxnType, Amount, ClosingBalance, ApprovalStatus, Remarks)
        VALUES
            (@ReferenceNo, @AccountId, @TargetAccountId, @TxnType, @Amount, @NewSourceBalance, @ApprovalStatus, @Remarks);

        COMMIT TRANSACTION;

        IF @ApprovalStatus = 'Flagged'
        BEGIN
            SET @StatusCode = 1;
            SET @StatusMessage = N'Transaction ' + @ReferenceNo + N' recorded and FLAGGED (> ₹50,000) for supervisor review.';
        END
        ELSE
        BEGIN
            SET @StatusCode = 0;
            SET @StatusMessage = N'Transaction ' + @ReferenceNo + N' posted successfully.';
        END
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        SET @StatusCode = -99;
        SET @StatusMessage = N'Transaction failed: ' + ERROR_MESSAGE();
    END CATCH
END
GO


-- ============================================================================
-- 2. usp_GetTransactions
--    Supports optional @CustomerId scoping for read-only User accounts.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_GetTransactions
    @AccountNumber      VARCHAR(20)     = NULL,
    @TxnType            VARCHAR(20)     = NULL,
    @ApprovalStatus     VARCHAR(20)     = NULL,
    @FromDate           DATE            = NULL,
    @ToDate             DATE            = NULL,
    @ReferenceNo        VARCHAR(30)     = NULL,
    @CustomerId         INT             = NULL,
    @SortExpression     VARCHAR(50)     = 'TxnDate',
    @SortDirection      VARCHAR(4)      = 'DESC',
    @PageIndex          INT             = 0,
    @PageSize           INT             = 10,
    @TotalRecords       INT             OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF @PageIndex < 0 SET @PageIndex = 0;
    IF @PageSize IS NULL OR @PageSize <= 0 SET @PageSize = 10;

    SET @SortDirection = UPPER(ISNULL(@SortDirection, 'DESC'));
    IF @SortDirection NOT IN ('ASC', 'DESC') SET @SortDirection = 'DESC';

    SET @AccountNumber  = NULLIF(LTRIM(RTRIM(@AccountNumber)), '');
    SET @TxnType        = NULLIF(LTRIM(RTRIM(@TxnType)), '');
    SET @ApprovalStatus = NULLIF(LTRIM(RTRIM(@ApprovalStatus)), '');
    SET @ReferenceNo    = NULLIF(LTRIM(RTRIM(@ReferenceNo)), '');

    SELECT @TotalRecords = COUNT(*)
    FROM WebFormAssignment.Transactions t
    INNER JOIN WebFormAssignment.Accounts src ON t.AccountId = src.AccountId
    LEFT  JOIN WebFormAssignment.Accounts tgt ON t.TargetAccountId = tgt.AccountId
    WHERE (@CustomerId IS NULL OR src.CustomerId = @CustomerId OR tgt.CustomerId = @CustomerId)
      AND (@AccountNumber IS NULL OR src.AccountNumber LIKE '%' + @AccountNumber + '%')
      AND (@TxnType IS NULL OR t.TxnType = @TxnType)
      AND (@ApprovalStatus IS NULL OR t.ApprovalStatus = @ApprovalStatus)
      AND (@FromDate IS NULL OR t.TxnDate >= CAST(@FromDate AS DATETIME2(0)))
      AND (@ToDate IS NULL OR t.TxnDate < DATEADD(DAY, 1, CAST(@ToDate AS DATETIME2(0))))
      AND (@ReferenceNo IS NULL OR t.ReferenceNo LIKE '%' + @ReferenceNo + '%');

    SELECT
        t.TxnId,
        t.ReferenceNo,
        t.AccountId,
        src.AccountNumber       AS SourceAccountNumber,
        c.FullName              AS CustomerName,
        t.TargetAccountId,
        tgt.AccountNumber       AS TargetAccountNumber,
        t.TxnType,
        t.Amount,
        t.ClosingBalance,
        t.TxnDate,
        t.ApprovalStatus,
        t.Remarks
    FROM WebFormAssignment.Transactions t
    INNER JOIN WebFormAssignment.Accounts src  ON t.AccountId = src.AccountId
    INNER JOIN WebFormAssignment.Customers c   ON src.CustomerId = c.CustomerId
    LEFT  JOIN WebFormAssignment.Accounts tgt  ON t.TargetAccountId = tgt.AccountId
    WHERE (@CustomerId IS NULL OR src.CustomerId = @CustomerId OR tgt.CustomerId = @CustomerId)
      AND (@AccountNumber IS NULL OR src.AccountNumber LIKE '%' + @AccountNumber + '%')
      AND (@TxnType IS NULL OR t.TxnType = @TxnType)
      AND (@ApprovalStatus IS NULL OR t.ApprovalStatus = @ApprovalStatus)
      AND (@FromDate IS NULL OR t.TxnDate >= CAST(@FromDate AS DATETIME2(0)))
      AND (@ToDate IS NULL OR t.TxnDate < DATEADD(DAY, 1, CAST(@ToDate AS DATETIME2(0))))
      AND (@ReferenceNo IS NULL OR t.ReferenceNo LIKE '%' + @ReferenceNo + '%')
    ORDER BY
        CASE WHEN @SortExpression = 'ReferenceNo'         AND @SortDirection = 'ASC'  THEN t.ReferenceNo END ASC,
        CASE WHEN @SortExpression = 'ReferenceNo'         AND @SortDirection = 'DESC' THEN t.ReferenceNo END DESC,
        CASE WHEN @SortExpression = 'SourceAccountNumber' AND @SortDirection = 'ASC'  THEN src.AccountNumber END ASC,
        CASE WHEN @SortExpression = 'SourceAccountNumber' AND @SortDirection = 'DESC' THEN src.AccountNumber END DESC,
        CASE WHEN @SortExpression = 'AccountNumber'       AND @SortDirection = 'ASC'  THEN src.AccountNumber END ASC,
        CASE WHEN @SortExpression = 'AccountNumber'       AND @SortDirection = 'DESC' THEN src.AccountNumber END DESC,
        CASE WHEN @SortExpression = 'TxnType'             AND @SortDirection = 'ASC'  THEN t.TxnType END ASC,
        CASE WHEN @SortExpression = 'TxnType'             AND @SortDirection = 'DESC' THEN t.TxnType END DESC,
        CASE WHEN @SortExpression = 'Amount'              AND @SortDirection = 'ASC'  THEN t.Amount END ASC,
        CASE WHEN @SortExpression = 'Amount'              AND @SortDirection = 'DESC' THEN t.Amount END DESC,
        CASE WHEN @SortExpression = 'ClosingBalance'      AND @SortDirection = 'ASC'  THEN t.ClosingBalance END ASC,
        CASE WHEN @SortExpression = 'ClosingBalance'      AND @SortDirection = 'DESC' THEN t.ClosingBalance END DESC,
        CASE WHEN @SortExpression = 'ApprovalStatus'      AND @SortDirection = 'ASC'  THEN t.ApprovalStatus END ASC,
        CASE WHEN @SortExpression = 'ApprovalStatus'      AND @SortDirection = 'DESC' THEN t.ApprovalStatus END DESC,
        CASE WHEN @SortExpression = 'TxnDate'             AND @SortDirection = 'ASC'  THEN t.TxnDate END ASC,
        CASE WHEN @SortExpression = 'TxnDate'             AND @SortDirection = 'DESC' THEN t.TxnDate END DESC,
        t.TxnId DESC
    OFFSET (@PageIndex * @PageSize) ROWS
    FETCH NEXT @PageSize ROWS ONLY;
END
GO


-- ============================================================================
-- 3. usp_UpdateTransactionReview
--    Write operation: allowed only for 'BankEmployee'.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_UpdateTransactionReview
    @TxnId              INT,
    @NewApprovalStatus  VARCHAR(20),
    @Remarks            NVARCHAR(250)   = NULL,
    @PerformedByRole    VARCHAR(20)     = 'BankEmployee',
    @StatusCode         INT             OUTPUT,
    @StatusMessage      NVARCHAR(250)   OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @CurrentStatus      VARCHAR(20),
            @TxnType            VARCHAR(20),
            @AccountId          INT,
            @TargetAccountId    INT,
            @Amount             DECIMAL(18, 2),
            @SourceBalance      DECIMAL(18, 2),
            @SourceType         VARCHAR(20),
            @TargetBalance      DECIMAL(18, 2),
            @TargetType         VARCHAR(20),
            @MinBalance         DECIMAL(18, 2);

    IF @PerformedByRole IS NULL OR @PerformedByRole <> 'BankEmployee'
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Access denied: Only BankEmployee role is permitted to review or update transactions.';
        RETURN;
    END

    IF @NewApprovalStatus NOT IN ('Posted', 'Flagged', 'Reversed')
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Invalid approval status.';
        RETURN;
    END

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @CurrentStatus = ApprovalStatus,
               @TxnType = TxnType,
               @AccountId = AccountId,
               @TargetAccountId = TargetAccountId,
               @Amount = Amount
        FROM WebFormAssignment.Transactions WITH (UPDLOCK, HOLDLOCK)
        WHERE TxnId = @TxnId;

        IF @CurrentStatus IS NULL
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Transaction record not found.';
            RETURN;
        END

        IF @CurrentStatus = 'Reversed'
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Reversed transactions are finalized and cannot be modified.';
            RETURN;
        END

        IF @CurrentStatus = 'Posted' AND @NewApprovalStatus <> 'Posted'
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Posted audit records cannot be transitioned to Flagged or Reversed via inline review.';
            RETURN;
        END

        IF @CurrentStatus = 'Flagged' AND @NewApprovalStatus = 'Reversed'
        BEGIN
            IF @TxnType = 'Deposit'
            BEGIN
                SELECT @SourceBalance = Balance, @SourceType = AccountType
                FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                WHERE AccountId = @AccountId;

                SET @MinBalance = CASE WHEN @SourceType = 'Savings' THEN 1000.00 ELSE 0.00 END;
                IF (@SourceBalance - @Amount) < @MinBalance
                BEGIN
                    ROLLBACK TRANSACTION;
                    SET @StatusCode = -1;
                    SET @StatusMessage = N'Cannot reverse deposit: source account balance would fall below required minimum.';
                    RETURN;
                END

                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance - @Amount
                WHERE AccountId = @AccountId;
            END
            ELSE IF @TxnType = 'Withdrawal'
            BEGIN
                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance + @Amount
                WHERE AccountId = @AccountId;
            END
            ELSE IF @TxnType = 'Transfer'
            BEGIN
                IF @TargetAccountId < @AccountId
                BEGIN
                    SELECT @TargetBalance = Balance, @TargetType = AccountType
                    FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                    WHERE AccountId = @TargetAccountId;

                    SELECT @SourceBalance = Balance
                    FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                    WHERE AccountId = @AccountId;
                END
                ELSE
                BEGIN
                    SELECT @SourceBalance = Balance
                    FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                    WHERE AccountId = @AccountId;

                    SELECT @TargetBalance = Balance, @TargetType = AccountType
                    FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                    WHERE AccountId = @TargetAccountId;
                END

                SET @MinBalance = CASE WHEN @TargetType = 'Savings' THEN 1000.00 ELSE 0.00 END;
                IF (@TargetBalance - @Amount) < @MinBalance
                BEGIN
                    ROLLBACK TRANSACTION;
                    SET @StatusCode = -1;
                    SET @StatusMessage = N'Cannot reverse transfer: target account lacks sufficient balance for clawback.';
                    RETURN;
                END

                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance + @Amount
                WHERE AccountId = @AccountId;

                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance - @Amount
                WHERE AccountId = @TargetAccountId;
            END
        END

        UPDATE WebFormAssignment.Transactions
        SET ApprovalStatus = @NewApprovalStatus,
            Remarks = @Remarks
        WHERE TxnId = @TxnId;

        COMMIT TRANSACTION;

        SET @StatusCode = 0;
        SET @StatusMessage = CASE
            WHEN @CurrentStatus = 'Flagged' AND @NewApprovalStatus = 'Reversed'
                THEN N'Transaction reversed and account balance(s) restored.'
            WHEN @CurrentStatus = 'Flagged' AND @NewApprovalStatus = 'Posted'
                THEN N'Flagged transaction approved and posted.'
            ELSE N'Transaction review remarks updated.'
        END;
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        SET @StatusCode = -99;
        SET @StatusMessage = N'Review update failed: ' + ERROR_MESSAGE();
    END CATCH
END
GO


-- ============================================================================
-- 4. usp_DeleteOrVoidTransaction
--    Write operation: allowed only for 'BankEmployee'.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_DeleteOrVoidTransaction
    @TxnId              INT,
    @PerformedByRole    VARCHAR(20)     = 'BankEmployee',
    @StatusCode         INT             OUTPUT,
    @StatusMessage      NVARCHAR(250)   OUTPUT
AS
BEGIN
    SET NOCOUNT ON;
    SET XACT_ABORT ON;

    DECLARE @CurrentStatus      VARCHAR(20),
            @TxnType            VARCHAR(20),
            @AccountId          INT,
            @TargetAccountId    INT,
            @Amount             DECIMAL(18, 2),
            @BalanceCheck       DECIMAL(18, 2),
            @AcctType           VARCHAR(20),
            @MinBalance         DECIMAL(18, 2);

    IF @PerformedByRole IS NULL OR @PerformedByRole <> 'BankEmployee'
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Access denied: Only BankEmployee role is permitted to void or delete transactions.';
        RETURN;
    END

    BEGIN TRY
        BEGIN TRANSACTION;

        SELECT @CurrentStatus = ApprovalStatus,
               @TxnType = TxnType,
               @AccountId = AccountId,
               @TargetAccountId = TargetAccountId,
               @Amount = Amount
        FROM WebFormAssignment.Transactions WITH (UPDLOCK, HOLDLOCK)
        WHERE TxnId = @TxnId;

        IF @CurrentStatus IS NULL
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Transaction not found.';
            RETURN;
        END

        IF @CurrentStatus = 'Posted'
        BEGIN
            ROLLBACK TRANSACTION;
            SET @StatusCode = -1;
            SET @StatusMessage = N'Audit Guard: Posted financial records cannot be deleted or voided.';
            RETURN;
        END

        IF @CurrentStatus = 'Flagged'
        BEGIN
            IF @TxnType = 'Deposit'
            BEGIN
                SELECT @BalanceCheck = Balance, @AcctType = AccountType
                FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                WHERE AccountId = @AccountId;

                SET @MinBalance = CASE WHEN @AcctType = 'Savings' THEN 1000.00 ELSE 0.00 END;
                IF (@BalanceCheck - @Amount) < @MinBalance
                BEGIN
                    ROLLBACK TRANSACTION;
                    SET @StatusCode = -1;
                    SET @StatusMessage = N'Cannot void deposit: balance would drop below minimum requirement.';
                    RETURN;
                END

                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance - @Amount
                WHERE AccountId = @AccountId;
            END
            ELSE IF @TxnType = 'Withdrawal'
            BEGIN
                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance + @Amount
                WHERE AccountId = @AccountId;
            END
            ELSE IF @TxnType = 'Transfer'
            BEGIN
                SELECT @BalanceCheck = Balance, @AcctType = AccountType
                FROM WebFormAssignment.Accounts WITH (UPDLOCK, HOLDLOCK)
                WHERE AccountId = @TargetAccountId;

                SET @MinBalance = CASE WHEN @AcctType = 'Savings' THEN 1000.00 ELSE 0.00 END;
                IF (@BalanceCheck - @Amount) < @MinBalance
                BEGIN
                    ROLLBACK TRANSACTION;
                    SET @StatusCode = -1;
                    SET @StatusMessage = N'Cannot void transfer: target account lacks sufficient funds to restore.';
                    RETURN;
                END

                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance + @Amount
                WHERE AccountId = @AccountId;

                UPDATE WebFormAssignment.Accounts
                SET Balance = Balance - @Amount
                WHERE AccountId = @TargetAccountId;
            END
        END

        DELETE FROM WebFormAssignment.Transactions
        WHERE TxnId = @TxnId;

        COMMIT TRANSACTION;

        SET @StatusCode = 0;
        SET @StatusMessage = N'Unposted/erroneous transaction voided and removed cleanly.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRANSACTION;

        SET @StatusCode = -99;
        SET @StatusMessage = N'Void operation failed: ' + ERROR_MESSAGE();
    END CATCH
END
GO


-- ============================================================================
-- 5. usp_GetBranchSummary
--    Supports optional @CustomerId scoping for read-only User accounts.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_GetBranchSummary
    @CustomerId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        ISNULL((
            SELECT SUM(t.Amount)
            FROM WebFormAssignment.Transactions t
            INNER JOIN WebFormAssignment.Accounts a ON t.AccountId = a.AccountId
            WHERE t.TxnType = 'Deposit'
              AND t.ApprovalStatus <> 'Reversed'
              AND (@CustomerId IS NULL OR a.CustomerId = @CustomerId)
        ), 0.00) AS TotalDeposits,

        ISNULL((
            SELECT SUM(t.Amount)
            FROM WebFormAssignment.Transactions t
            INNER JOIN WebFormAssignment.Accounts a ON t.AccountId = a.AccountId
            WHERE t.TxnType = 'Withdrawal'
              AND t.ApprovalStatus <> 'Reversed'
              AND (@CustomerId IS NULL OR a.CustomerId = @CustomerId)
        ), 0.00) AS TotalWithdrawals,

        (
            SELECT COUNT(*)
            FROM WebFormAssignment.Transactions t
            INNER JOIN WebFormAssignment.Accounts a ON t.AccountId = a.AccountId
            WHERE t.ApprovalStatus = 'Flagged'
              AND (@CustomerId IS NULL OR a.CustomerId = @CustomerId)
        ) AS FlaggedCount,

        (
            SELECT COUNT(*)
            FROM WebFormAssignment.Accounts a
            WHERE a.AccountStatus = 'Active'
              AND (@CustomerId IS NULL OR a.CustomerId = @CustomerId)
        ) AS ActiveAccounts;
END
GO


-- ============================================================================
-- 6. Helper SP: usp_GetAccountsForTeller
--    Supports optional @CustomerId scoping for read-only User accounts.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_GetAccountsForTeller
    @CustomerId INT = NULL
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        a.AccountId,
        a.AccountNumber,
        c.FullName,
        a.AccountType,
        a.Balance,
        a.DailyWithdrawalLimit,
        a.AccountStatus,
        (a.DailyWithdrawalLimit - ISNULL((
            SELECT SUM(t.Amount)
            FROM WebFormAssignment.Transactions t
            WHERE t.AccountId = a.AccountId
              AND t.TxnType = 'Withdrawal'
              AND t.ApprovalStatus <> 'Reversed'
              AND t.TxnDate >= CAST(SYSDATETIME() AS DATE)
        ), 0.00)) AS RemainingDailyLimit,
        (a.AccountNumber + ' - ' + c.FullName + ' (' + a.AccountType + ', ' + a.AccountStatus + ')') AS DisplayText
    FROM WebFormAssignment.Accounts a
    INNER JOIN WebFormAssignment.Customers c ON a.CustomerId = c.CustomerId
    WHERE (@CustomerId IS NULL OR a.CustomerId = @CustomerId)
    ORDER BY a.AccountNumber ASC;
END
GO


-- ============================================================================
-- 7. Auth SP: usp_AuthenticateUser
--    Fetches active user record by Username for C# PBKDF2 password verification.
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_AuthenticateUser
    @Username NVARCHAR(50)
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        UserId,
        Username,
        PasswordHash,
        Role,
        CustomerId,
        IsActive
    FROM WebFormAssignment.Users
    WHERE Username = LTRIM(RTRIM(@Username))
      AND IsActive = 1;
END
GO


-- ============================================================================
-- 8. Auth SP: usp_CreateUser
--    Creates a new login account (User or BankEmployee).
-- ============================================================================
CREATE OR ALTER PROCEDURE WebFormAssignment.usp_CreateUser
    @Username       NVARCHAR(50),
    @PasswordHash   NVARCHAR(256),
    @Role           VARCHAR(20),
    @CustomerId     INT             = NULL,
    @StatusCode     INT             OUTPUT,
    @StatusMessage  NVARCHAR(250)   OUTPUT
AS
BEGIN
    SET NOCOUNT ON;

    IF @Role NOT IN ('User', 'BankEmployee')
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Invalid role. Allowed: User, BankEmployee.';
        RETURN;
    END

    IF NULLIF(LTRIM(RTRIM(@Username)), N'') IS NULL
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Username is required.';
        RETURN;
    END

    IF EXISTS (SELECT 1 FROM WebFormAssignment.Users WHERE Username = LTRIM(RTRIM(@Username)))
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Username already exists.';
        RETURN;
    END

    IF @CustomerId IS NOT NULL AND NOT EXISTS (SELECT 1 FROM WebFormAssignment.Customers WHERE CustomerId = @CustomerId)
    BEGIN
        SET @StatusCode = -1;
        SET @StatusMessage = N'Linked CustomerId does not exist.';
        RETURN;
    END

    INSERT INTO WebFormAssignment.Users (Username, PasswordHash, Role, CustomerId, IsActive)
    VALUES (LTRIM(RTRIM(@Username)), @PasswordHash, @Role, @CustomerId, 1);

    SET @StatusCode = 0;
    SET @StatusMessage = N'User account created successfully.';
END
GO

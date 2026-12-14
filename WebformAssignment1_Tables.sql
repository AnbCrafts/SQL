-- ============================================================================
-- VaultPulse WebForms - Database Schema, Normalized Tables & Seed Data
-- Schema: WebFormAssignment
-- ============================================================================

-- 1. Create Schema
IF NOT EXISTS (SELECT 1 FROM sys.schemas WHERE name = N'WebFormAssignment')
BEGIN
    EXEC(N'CREATE SCHEMA [WebFormAssignment]');
END
GO

-- ============================================================================
-- 2. Customers Table
-- ============================================================================
IF OBJECT_ID(N'WebFormAssignment.Customers', N'U') IS NULL
BEGIN
    CREATE TABLE WebFormAssignment.Customers
    (
        CustomerId  INT             IDENTITY(1,1) NOT NULL,
        FullName    NVARCHAR(120)   NOT NULL,
        PANNumber   VARCHAR(10)     NOT NULL,
        MobileNo    VARCHAR(15)     NOT NULL,
        KYCStatus   VARCHAR(20)     NOT NULL
            CONSTRAINT DF_Customers_KYCStatus DEFAULT ('Verified'),
        CreatedAt   DATETIME2(0)    NOT NULL
            CONSTRAINT DF_Customers_CreatedAt DEFAULT (SYSDATETIME()),

        CONSTRAINT PK_Customers
            PRIMARY KEY CLUSTERED (CustomerId),
        CONSTRAINT UQ_Customers_PANNumber
            UNIQUE (PANNumber),
        CONSTRAINT UQ_Customers_MobileNo
            UNIQUE (MobileNo),
        CONSTRAINT CK_Customers_PANLength
            CHECK (LEN(LTRIM(RTRIM(PANNumber))) = 10),
        CONSTRAINT CK_Customers_KYCStatus
            CHECK (KYCStatus IN ('Pending', 'Verified', 'Rejected'))
    );
END
GO

-- ============================================================================
-- 3. Accounts Table
-- ============================================================================
IF OBJECT_ID(N'WebFormAssignment.Accounts', N'U') IS NULL
BEGIN
    CREATE TABLE WebFormAssignment.Accounts
    (
        AccountId               INT             IDENTITY(1,1) NOT NULL,
        AccountNumber           VARCHAR(20)     NOT NULL,
        CustomerId              INT             NOT NULL,
        AccountType             VARCHAR(20)     NOT NULL,
        Balance                 DECIMAL(18, 2)  NOT NULL
            CONSTRAINT DF_Accounts_Balance DEFAULT (0.00),
        DailyWithdrawalLimit    DECIMAL(18, 2)  NOT NULL
            CONSTRAINT DF_Accounts_DailyWithdrawalLimit DEFAULT (50000.00),
        AccountStatus           VARCHAR(20)     NOT NULL
            CONSTRAINT DF_Accounts_AccountStatus DEFAULT ('Active'),

        CONSTRAINT PK_Accounts
            PRIMARY KEY CLUSTERED (AccountId),
        CONSTRAINT UQ_Accounts_AccountNumber
            UNIQUE (AccountNumber),
        CONSTRAINT FK_Accounts_Customers
            FOREIGN KEY (CustomerId)
            REFERENCES WebFormAssignment.Customers (CustomerId),
        CONSTRAINT CK_Accounts_AccountType
            CHECK (AccountType IN ('Savings', 'Current')),
        CONSTRAINT CK_Accounts_Balance
            CHECK (Balance >= 0.00),
        CONSTRAINT CK_Accounts_DailyWithdrawalLimit
            CHECK (DailyWithdrawalLimit > 0.00),
        CONSTRAINT CK_Accounts_AccountStatus
            CHECK (AccountStatus IN ('Active', 'Frozen', 'Closed'))
    );
END
GO

-- ============================================================================
-- 4. Transactions Table
-- ============================================================================
IF OBJECT_ID(N'WebFormAssignment.Transactions', N'U') IS NULL
BEGIN
    CREATE TABLE WebFormAssignment.Transactions
    (
        TxnId           INT             IDENTITY(1,1) NOT NULL,
        ReferenceNo     VARCHAR(30)     NOT NULL,
        AccountId       INT             NOT NULL,
        TargetAccountId INT             NULL,
        TxnType         VARCHAR(20)     NOT NULL,
        Amount          DECIMAL(18, 2)  NOT NULL,
        ClosingBalance  DECIMAL(18, 2)  NOT NULL,
        TxnDate         DATETIME2(0)    NOT NULL
            CONSTRAINT DF_Transactions_TxnDate DEFAULT (SYSDATETIME()),
        ApprovalStatus  VARCHAR(20)     NOT NULL
            CONSTRAINT DF_Transactions_ApprovalStatus DEFAULT ('Posted'),
        Remarks         NVARCHAR(250)   NULL,

        CONSTRAINT PK_Transactions
            PRIMARY KEY CLUSTERED (TxnId),
        CONSTRAINT UQ_Transactions_ReferenceNo
            UNIQUE (ReferenceNo),
        CONSTRAINT FK_Transactions_SourceAccount
            FOREIGN KEY (AccountId)
            REFERENCES WebFormAssignment.Accounts (AccountId),
        CONSTRAINT FK_Transactions_TargetAccount
            FOREIGN KEY (TargetAccountId)
            REFERENCES WebFormAssignment.Accounts (AccountId),
        CONSTRAINT CK_Transactions_TxnType
            CHECK (TxnType IN ('Deposit', 'Withdrawal', 'Transfer')),
        CONSTRAINT CK_Transactions_Amount
            CHECK (Amount > 0.00),
        CONSTRAINT CK_Transactions_ClosingBalance
            CHECK (ClosingBalance >= 0.00),
        CONSTRAINT CK_Transactions_ApprovalStatus
            CHECK (ApprovalStatus IN ('Posted', 'Flagged', 'Reversed')),
        CONSTRAINT CK_Transactions_NoSelfTransfer
            CHECK (TargetAccountId IS NULL OR TargetAccountId <> AccountId),
        CONSTRAINT CK_Transactions_TransferTarget
            CHECK (
                (TxnType = 'Transfer' AND TargetAccountId IS NOT NULL)
                OR
                (TxnType IN ('Deposit', 'Withdrawal') AND TargetAccountId IS NULL)
            )
    );
END
GO

-- ============================================================================
-- 5. Users Table (Authentication & RBAC: User [read-only] / BankEmployee [read+write])
-- ============================================================================
IF OBJECT_ID(N'WebFormAssignment.Users', N'U') IS NULL
BEGIN
    CREATE TABLE WebFormAssignment.Users
    (
        UserId          INT             IDENTITY(1,1) NOT NULL,
        Username        NVARCHAR(50)    NOT NULL,
        PasswordHash    NVARCHAR(256)   NOT NULL,
        Role            VARCHAR(20)     NOT NULL,
        CustomerId      INT             NULL,
        IsActive        BIT             NOT NULL
            CONSTRAINT DF_Users_IsActive DEFAULT (1),
        CreatedAt       DATETIME2(0)    NOT NULL
            CONSTRAINT DF_Users_CreatedAt DEFAULT (SYSDATETIME()),

        CONSTRAINT PK_Users
            PRIMARY KEY CLUSTERED (UserId),
        CONSTRAINT UQ_Users_Username
            UNIQUE (Username),
        CONSTRAINT FK_Users_Customers
            FOREIGN KEY (CustomerId)
            REFERENCES WebFormAssignment.Customers (CustomerId),
        CONSTRAINT CK_Users_Role
            CHECK (Role IN ('User', 'BankEmployee'))
    );
END
GO

-- ============================================================================
-- 6. Performance Indexes (for Ledger Filtering & Daily Limit Lookups)
-- ============================================================================
IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Accounts_CustomerId' AND object_id = OBJECT_ID(N'WebFormAssignment.Accounts'))
BEGIN
    CREATE NONCLUSTERED INDEX IX_Accounts_CustomerId
        ON WebFormAssignment.Accounts (CustomerId);
END

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Transactions_AccountId_TxnDate' AND object_id = OBJECT_ID(N'WebFormAssignment.Transactions'))
BEGIN
    CREATE NONCLUSTERED INDEX IX_Transactions_AccountId_TxnDate
        ON WebFormAssignment.Transactions (AccountId, TxnDate DESC)
        INCLUDE (TxnType, Amount, ApprovalStatus);
END

IF NOT EXISTS (SELECT 1 FROM sys.indexes WHERE name = N'IX_Transactions_ApprovalStatus_TxnDate' AND object_id = OBJECT_ID(N'WebFormAssignment.Transactions'))
BEGIN
    CREATE NONCLUSTERED INDEX IX_Transactions_ApprovalStatus_TxnDate
        ON WebFormAssignment.Transactions (ApprovalStatus, TxnDate DESC);
END
GO

-- ============================================================================
-- 7. Seed Data (Idempotent)
-- ============================================================================
IF NOT EXISTS (SELECT 1 FROM WebFormAssignment.Customers)
BEGIN
    INSERT INTO WebFormAssignment.Customers (FullName, PANNumber, MobileNo, KYCStatus)
    VALUES
        (N'Aarav Sharma',  'ABCDE1234F', '9876543210', 'Verified'),
        (N'Priya Nair',    'PQRSX5678K', '9876543211', 'Verified'),
        (N'Rohan Mehta',   'LMNOP9012Q', '9876543212', 'Pending');

    INSERT INTO WebFormAssignment.Accounts
        (AccountNumber, CustomerId, AccountType, Balance, DailyWithdrawalLimit, AccountStatus)
    VALUES
        ('VP10010001', 1, 'Savings', 75000.00,  50000.00,  'Active'),
        ('VP10010002', 2, 'Current', 150000.00, 100000.00, 'Active'),
        ('VP10010003', 1, 'Savings', 2500.00,   25000.00,  'Active'),
        ('VP10010004', 3, 'Savings', 12000.00,  25000.00,  'Frozen');

    INSERT INTO WebFormAssignment.Transactions
        (ReferenceNo, AccountId, TargetAccountId, TxnType, Amount, ClosingBalance, ApprovalStatus, Remarks)
    VALUES
        ('TXN-20261130-0001', 1, NULL, 'Deposit',    25000.00, 75000.00,  'Posted',  N'Initial counter deposit'),
        ('TXN-20261130-0002', 2, NULL, 'Withdrawal', 60000.00, 150000.00, 'Flagged', N'High-value withdrawal pending supervisor review');
END
GO

-- Seed demo logins (Passwords: employee1 -> Bank@123 | aarav.user -> User@123)
IF NOT EXISTS (SELECT 1 FROM WebFormAssignment.Users WHERE Username = N'employee1')
BEGIN
    INSERT INTO WebFormAssignment.Users (Username, PasswordHash, Role, CustomerId, IsActive)
    VALUES
        (N'employee1',  N'v1$10000$VTCSxvqr2QJ1N8WUYYLHdw==$Z3OrA3IqRqrm+xXp04bCljIUo9eBNpnhvs2SB2nGWnA=', 'BankEmployee', NULL, 1),
        (N'aarav.user', N'v1$10000$1JT5+OGRMbBsD7Ee1dA2vQ==$YX8DA9H3G7InOuNQzVFptGmcSw6k2rMYWfi27GQyCjY=', 'User',         1,    1);
END
GO


select * from WebFormAssignment.Accounts
select * from WebFormAssignment.Customers
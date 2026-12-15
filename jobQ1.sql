IF DB_ID('SCHEMEDB') IS NULL
BEGIN
    CREATE DATABASE [SCHEMEDB];
END;
GO

CREATE OR ALTER FUNCTION [dbo].[SplitString]
(
    @Input VARCHAR(MAX),
    @Delimiter VARCHAR(10)
)
RETURNS @Output TABLE (id_value VARCHAR(100))
AS
BEGIN
    DECLARE @Start INT = 1;
    DECLARE @End INT;
    DECLARE @Len INT = LEN(@Input);
    DECLARE @DelimLen INT = LEN(@Delimiter);

    IF @Input IS NULL OR @Len = 0 OR @DelimLen = 0
        RETURN;

    WHILE @Start <= @Len
    BEGIN
        SET @End = CHARINDEX(@Delimiter, @Input, @Start);
        IF @End = 0
            SET @End = @Len + 1;

        INSERT INTO @Output (id_value)
        VALUES (LTRIM(RTRIM(SUBSTRING(@Input, @Start, @End - @Start))));

        SET @Start = @End + @DelimLen;
    END

    RETURN;
END;
GO

IF OBJECT_ID('[SCHEMEDB].[dbo].[scheme_mstr]', 'U') IS NULL
BEGIN
    CREATE TABLE [SCHEMEDB].[dbo].[scheme_mstr]
    (
        sch_scheme_code VARCHAR(50) NOT NULL PRIMARY KEY,
        sch_scheme_name VARCHAR(200) NOT NULL
    );
END;

IF OBJECT_ID('[SCHEMEDB].[dbo].[gift_mstr]', 'U') IS NULL
BEGIN
    CREATE TABLE [SCHEMEDB].[dbo].[gift_mstr]
    (
        gf_gift_id INT NOT NULL PRIMARY KEY,
        gf_gift_name VARCHAR(200) NOT NULL
    );
END;

IF OBJECT_ID('[dbo].[depot_mstr]', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[depot_mstr]
    (
        depot_code VARCHAR(50) NOT NULL PRIMARY KEY,
        depot_name VARCHAR(150) NOT NULL,
        depot_regn VARCHAR(100) NOT NULL
    );
END;

IF OBJECT_ID('[dbo].[scheme_mstr]', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[scheme_mstr]
    (
        sch_srl_no VARCHAR(50) NOT NULL PRIMARY KEY,
        sch_scheme_code VARCHAR(50) NOT NULL,
        sch_scheme_name VARCHAR(200) NOT NULL
    );
END;

IF OBJECT_ID('[dbo].[cn59sm_applicable_gift]', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[cn59sm_applicable_gift]
    (
        csag_gift_id INT NOT NULL,
        csag_gift_name VARCHAR(200) NOT NULL,
        csag_scheme_id VARCHAR(50) NOT NULL,
        csag_gift_type VARCHAR(50) NOT NULL
    );
END;

IF OBJECT_ID('[dbo].[te_trip_event_hdr]', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[te_trip_event_hdr]
    (
        teh_hdr_id INT NOT NULL PRIMARY KEY,
        teh_scheme_type VARCHAR(50) NULL,
        teh_depot_code VARCHAR(500) NULL,
        teh_scheme_srl_no VARCHAR(50) NULL,
        teh_trip_id INT NULL,
        teh_confirm_yn CHAR(1) NULL
    );
END;

IF OBJECT_ID('[dbo].[te_event_beneficiary_dtls]', 'U') IS NULL
BEGIN
    CREATE TABLE [dbo].[te_event_beneficiary_dtls]
    (
        teb_event_hdr_id INT NOT NULL,
        teb_beneficiary_type VARCHAR(50) NULL,
        teb_beneficiary_name VARCHAR(200) NULL,
        teb_beneficiary_code VARCHAR(50) NULL,
        teb_bill_to_code VARCHAR(50) NULL,
        teb_gstin_no VARCHAR(20) NULL,
        teb_pan_no VARCHAR(20) NULL,
        teb_per_pax_value DECIMAL(18, 2) NULL,
        teb_participated_person_count INT NULL,
        teb_total_value_of_benefit DECIMAL(18, 2) NULL,
        teb_tds_rate DECIMAL(18, 2) NULL,
        teb_tds_amount DECIMAL(18, 2) NULL,
        created_date DATETIME NULL
    );
END;
GO

IF NOT EXISTS (SELECT 1 FROM [SCHEMEDB].[dbo].[scheme_mstr] WHERE sch_scheme_code = 'HO-SCH-01')
BEGIN
    INSERT INTO [SCHEMEDB].[dbo].[scheme_mstr] (sch_scheme_code, sch_scheme_name)
    VALUES ('HO-SCH-01', 'Annual HO Trip Scheme');
END;

IF NOT EXISTS (SELECT 1 FROM [SCHEMEDB].[dbo].[gift_mstr] WHERE gf_gift_id = 101)
BEGIN
    INSERT INTO [SCHEMEDB].[dbo].[gift_mstr] (gf_gift_id, gf_gift_name)
    VALUES (101, 'Dubai Trip');
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[depot_mstr])
BEGIN
    INSERT INTO [dbo].[depot_mstr] (depot_code, depot_name, depot_regn)
    VALUES
        ('D01', 'Mumbai Depot', 'West'),
        ('D02', 'Pune Depot', 'West'),
        ('D03', 'Delhi Depot', 'North');
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[scheme_mstr] WHERE sch_srl_no = '1')
BEGIN
    INSERT INTO [dbo].[scheme_mstr] (sch_srl_no, sch_scheme_code, sch_scheme_name)
    VALUES ('1', 'DEP-SCH-01', 'West Zone Depot Scheme');
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[cn59sm_applicable_gift] WHERE csag_gift_id = 201 AND csag_scheme_id = '1')
BEGIN
    INSERT INTO [dbo].[cn59sm_applicable_gift] (csag_gift_id, csag_gift_name, csag_scheme_id, csag_gift_type)
    VALUES (201, 'Goa Trip', '1', 'TRIP');
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[te_trip_event_hdr])
BEGIN
    INSERT INTO [dbo].[te_trip_event_hdr] (teh_hdr_id, teh_scheme_type, teh_depot_code, teh_scheme_srl_no, teh_trip_id, teh_confirm_yn)
    VALUES
        (1, 'Depot_Scheme', 'D01,D02', '1', 201, 'Y'),
        (2, 'HO_Scheme', 'D03', 'HO-SCH-01', 101, 'Y');
END;

IF NOT EXISTS (SELECT 1 FROM [dbo].[te_event_beneficiary_dtls])
BEGIN
    INSERT INTO [dbo].[te_event_beneficiary_dtls]
    (
        teb_event_hdr_id,
        teb_beneficiary_type,
        teb_beneficiary_name,
        teb_beneficiary_code,
        teb_bill_to_code,
        teb_gstin_no,
        teb_pan_no,
        teb_per_pax_value,
        teb_participated_person_count,
        teb_total_value_of_benefit,
        teb_tds_rate,
        teb_tds_amount,
        created_date
    )
    VALUES
        (1, 'Dealer', 'ABC Traders', 'DLR001', 'ACC001', '27ABCDE1234F1Z5', 'ABCDE1234F', 15000.00, 2, 30000.00, 10.00, 3000.00, GETDATE()),
        (2, 'Dealer', 'XYZ Enterprises', 'DLR002', 'ACC002', '07XYZAB5678G1Z2', 'XYZAB5678G', 25000.00, 1, 25000.00, 10.00, 2500.00, GETDATE());
END;
GO


-- Procedure 


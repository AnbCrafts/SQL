USE [BERGER_MOBILE_APP_DB];
GO

CREATE OR ALTER PROC [dbo].[SchemeTrip_BeneficiaryWise_Status_Report_Get]
AS
BEGIN
    SET NOCOUNT ON;

    SELECT
        CASE
            WHEN ISNULL(hdr.[teh_scheme_type], 'Depot_Scheme') = 'Depot_Scheme' THEN
                (
                    SELECT TOP 1 dm.depot_regn
                    FROM [dbo].[depot_mstr] dm WITH (NOLOCK)
                    WHERE dm.depot_code IN (SELECT DISTINCT id_value FROM [dbo].[SplitString](hdr.[teh_depot_code], ','))
                )
            ELSE
                ISNULL(
                    STUFF((
                        SELECT DISTINCT ',' + dm.[depot_regn]
                        FROM [dbo].[depot_mstr] dm WITH (NOLOCK)
                        WHERE dm.depot_code IN (SELECT DISTINCT id_value FROM [dbo].[SplitString](hdr.[teh_depot_code], ','))
                        FOR XML PATH(''), TYPE
                    ).value('.', 'VARCHAR(MAX)'), 1, 1, ''),
                    ''
                )
        END AS [Region],
        STUFF((
            SELECT ',' + CONVERT(VARCHAR(200), dm.depot_code + ' : ' + dm.depot_name)
            FROM [dbo].[depot_mstr] dm WITH (NOLOCK)
            WHERE dm.depot_code IN (SELECT DISTINCT id_value FROM [dbo].[SplitString](hdr.[teh_depot_code], ','))
            FOR XML PATH(''), TYPE
        ).value('.', 'VARCHAR(MAX)'), 1, 1, '') AS [Depot Name],
        CASE
            WHEN hdr.[teh_scheme_type] = 'HO_Scheme'
                THEN (SELECT TOP 1 sch_scheme_name FROM [SCHEMEDB].[dbo].[scheme_mstr] WITH (NOLOCK) WHERE sch_scheme_code = hdr.[teh_scheme_srl_no])
            ELSE (SELECT TOP 1 sch_scheme_name FROM [dbo].[scheme_mstr] WITH (NOLOCK) WHERE CAST(sch_srl_no AS VARCHAR(50)) = hdr.[teh_scheme_srl_no])
        END AS [Scheme Name],
        CASE
            WHEN hdr.[teh_scheme_type] = 'HO_Scheme'
                THEN (SELECT TOP 1 sch_scheme_code FROM [SCHEMEDB].[dbo].[scheme_mstr] WITH (NOLOCK) WHERE sch_scheme_code = hdr.[teh_scheme_srl_no])
            ELSE (SELECT TOP 1 sch_scheme_code FROM [dbo].[scheme_mstr] WITH (NOLOCK) WHERE CAST(sch_srl_no AS VARCHAR(50)) = hdr.[teh_scheme_srl_no])
        END AS [Scheme Code],
        CASE
            WHEN hdr.[teh_scheme_type] = 'HO_Scheme'
                THEN (SELECT TOP 1 gf_gift_name FROM [SCHEMEDB].[dbo].[gift_mstr] WITH (NOLOCK) WHERE gf_gift_id = hdr.[teh_trip_id])
            ELSE (SELECT TOP 1 csag_gift_name FROM [dbo].[cn59sm_applicable_gift] WITH (NOLOCK) WHERE csag_gift_id = hdr.[teh_trip_id] AND csag_scheme_id = hdr.[teh_scheme_srl_no] AND csag_gift_type = 'TRIP')
        END AS [Trip Name],
        ISNULL(bd.teb_beneficiary_type, '') AS [Beneficiary Type],
        ISNULL(bd.teb_beneficiary_name, '') AS [Beneficiary Name],
        ISNULL(bd.teb_beneficiary_code, '') AS [Dealer Code],
        ISNULL(bd.teb_bill_to_code, '') AS [Account No],
        ISNULL(bd.teb_gstin_no, '') AS [GSTIN No],
        ISNULL(bd.teb_pan_no, '') AS [PAN No],
        ISNULL(bd.teb_per_pax_value, 0) AS [Per Pax Amount],
        ISNULL(bd.teb_participated_person_count, 0) AS [No of Beneficiary],
        ISNULL(bd.teb_total_value_of_benefit, 0) AS [Beneficiary Total Value],
        ISNULL(bd.teb_tds_rate, 0) AS [TDS Rate],
        ISNULL(bd.teb_tds_amount, 0) AS [TDS Amount],
        CONVERT(VARCHAR(10), bd.created_date, 103) AS [Created On]
    FROM [dbo].[te_trip_event_hdr] hdr WITH (NOLOCK)
    INNER JOIN [dbo].[te_event_beneficiary_dtls] bd WITH (NOLOCK)
        ON bd.teb_event_hdr_id = hdr.teh_hdr_id
    WHERE hdr.teh_hdr_id <> 11
      AND ISNULL(hdr.teh_confirm_yn, '') = 'Y'
      AND hdr.active = 'Y'
      AND bd.active = 'Y'
    ORDER BY [Region];
END;
GO

Exec [sp_FetchAllSheetDetails]
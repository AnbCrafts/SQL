CREATE PROC [dbo].[BS_Tracker_UserLogin_CheckCreadentials_Availability_Get]
    @userId VARCHAR(20),
    @foundCredentials BIT OUT
AS
BEGIN
    SET NOCOUNT ON;

    DECLARE @mail VARCHAR(100);
    DECLARE @phone VARCHAR(10);

    BEGIN TRY
        SELECT
            @mail = NULLIF(LTRIM(RTRIM(usp_mailid)), ''),
            @phone = NULLIF(LTRIM(RTRIM(usp_mobile)), '')
        FROM [dbo].[user_profile]
        WHERE usp_user_id = @userId;

        IF @mail IS NOT NULL OR @phone IS NOT NULL
            SET @foundCredentials = 1;
        ELSE
            SET @foundCredentials = 0;
    END TRY
    BEGIN CATCH
        THROW;
    END CATCH
END
GO

CREATE PROC [dbo].[BS_Tracker_UserLogin_Credentials_Update]
    @userId VARCHAR(20),
    @mobile VARCHAR(20),
    @email VARCHAR(320),
    @message VARCHAR(200) OUT
AS
BEGIN
    SET NOCOUNT ON;

    SET @userId = LTRIM(RTRIM(@userId));
    SET @mobile = LTRIM(RTRIM(@mobile));
    SET @email = LTRIM(RTRIM(@email));

    IF @userId IS NULL OR @userId = ''
    BEGIN
        SET @message = 'User ID is required.';
        RETURN;
    END

    IF @mobile IS NULL
       OR @mobile NOT LIKE '[0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9][0-9]'
    BEGIN
        SET @message = 'Mobile Number must be valid and exactly 10 digits.';
        RETURN;
    END

    IF @mobile LIKE '0%'
       OR @mobile = REPLICATE(LEFT(@mobile, 1), 10)
       OR @mobile IN ('1234567890', '0123456789', '9876543210', '0987654321')
    BEGIN
        SET @message = 'Invalid Mobile Number.';
        RETURN;
    END

    IF @email IS NULL
       OR @email = ''
       OR LEN(@email) > 100
       OR @email NOT LIKE '_%@_%._%'
       OR @email LIKE '%@%@%'
       OR @email LIKE '% %'
       OR @email LIKE '%..%'
       OR @email LIKE '.%' OR @email LIKE '%.'
       OR @email LIKE '%.@%' OR @email LIKE '%@.%'
       OR @email LIKE '%[^a-zA-Z0-9.@_%+-]%'
       OR CHARINDEX('.', REVERSE(@email)) < 3
    BEGIN
        SET @message = 'Email must be valid and in the form - xyz@abc.com.';
        RETURN;
    END

    BEGIN TRY
        BEGIN TRAN;

        UPDATE [dbo].[user_profile]
        SET usp_mailid = @email,
            usp_mobile = @mobile
        WHERE usp_user_id = @userId;

        IF @@ROWCOUNT = 0
        BEGIN
            ROLLBACK TRAN;
            SET @message = 'Updating User Email and Phone number failed.';
            RETURN;
        END

        COMMIT TRAN;
        SET @message = 'User Email and Phone number updated successfully.';
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0
            ROLLBACK TRAN;
        THROW;
    END CATCH
END
GO

select usp_user_id,usp_pswd from user_profile where usp_mailid IS NULL AND usp_mobile IS NULL AND active = 'Y'

--verification of procedure [BS_Tracker_UserLogin_CheckCreadentials_Availability_Get]
declare @found BIT
EXEC [BS_Tracker_UserLogin_CheckCreadentials_Availability_Get] 'ACC02',@found OUT
SELECT @found AS FOUND


-- Verification of procedure [dbo].[BS_Tracker_UserLogin_Credentials_Update] with edge cases
DECLARE @text VARCHAR(200);

-- ========================
-- 1. USER ID EDGE CASES
-- ========================

-- Null User ID
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] NULL, '9123456780', 'valid@example.com', @text OUT;
PRINT 'Null User ID -> ' + ISNULL(@text, 'NULL');

-- Empty User ID
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] '', '9123456780', 'valid@example.com', @text OUT;
PRINT 'Empty User ID -> ' + ISNULL(@text, 'NULL');

-- Whitespace User ID
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] '   ', '9123456780', 'valid@example.com', @text OUT;
PRINT 'Whitespace User ID -> ' + ISNULL(@text, 'NULL');

-- Non-existent User ID
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'NON_EXISTENT_USER', '9123456780', 'valid@example.com', @text OUT;
PRINT 'Non-existent User ID -> ' + ISNULL(@text, 'NULL');

-- ========================
-- 2. MOBILE EDGE CASES
-- ========================

-- Null Mobile number
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', NULL, 'valid@example.com', @text OUT;
PRINT 'Null Mobile -> ' + ISNULL(@text, 'NULL');

-- Empty Mobile number
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '', 'valid@example.com', @text OUT;
PRINT 'Empty Mobile -> ' + ISNULL(@text, 'NULL');

-- Less than 10 digits
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '91234', 'valid@example.com', @text OUT;
PRINT 'Less than 10 digits -> ' + ISNULL(@text, 'NULL');

-- More than 10 digits
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '912345678901', 'valid@example.com', @text OUT;
PRINT 'More than 10 digits -> ' + ISNULL(@text, 'NULL');

-- Letters/symbols in Mobile number
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '91234abc80', 'valid@example.com', @text OUT;
PRINT 'Non-numeric Mobile -> ' + ISNULL(@text, 'NULL');

-- Spaces inside Mobile number
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '91234 5678', 'valid@example.com', @text OUT;
PRINT 'Spaces in Mobile -> ' + ISNULL(@text, 'NULL');

-- Mobile starting with 0
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '0912345678', 'valid@example.com', @text OUT;
PRINT 'Starts with 0 -> ' + ISNULL(@text, 'NULL');

-- Repeated dummy digits (1111111111)
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '1111111111', 'valid@example.com', @text OUT;
PRINT 'Repeated 1s -> ' + ISNULL(@text, 'NULL');

-- Repeated dummy digits (2222222222)
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '2222222222', 'valid@example.com', @text OUT;
PRINT 'Repeated 2s -> ' + ISNULL(@text, 'NULL');

-- Sequential dummy number (1234567890)
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '1234567890', 'valid@example.com', @text OUT;
PRINT 'Sequential 1234567890 -> ' + ISNULL(@text, 'NULL');

-- Sequential dummy number (9876543210)
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9876543210', 'valid@example.com', @text OUT;
PRINT 'Sequential 9876543210 -> ' + ISNULL(@text, 'NULL');

-- ========================
-- 3. EMAIL EDGE CASES
-- ========================

-- Null Email
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', NULL, @text OUT;
PRINT 'Null Email -> ' + ISNULL(@text, 'NULL');

-- Empty Email
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', '', @text OUT;
PRINT 'Empty Email -> ' + ISNULL(@text, 'NULL');

-- Email exceeding 100 characters
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'very.long.email.address.exceeding.one.hundred.characters.for.testing.validation.purposes@exampledomain.com', @text OUT;
PRINT 'Email > 100 chars -> ' + ISNULL(@text, 'NULL');

-- Email missing '@'
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'userexample.com', @text OUT;
PRINT 'Missing @ -> ' + ISNULL(@text, 'NULL');

-- Email missing domain dot
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user@example', @text OUT;
PRINT 'Missing domain dot -> ' + ISNULL(@text, 'NULL');

-- Email with multiple '@'
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user@test@example.com', @text OUT;
PRINT 'Multiple @ -> ' + ISNULL(@text, 'NULL');

-- Email with space inside
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user name@example.com', @text OUT;
PRINT 'Space in Email -> ' + ISNULL(@text, 'NULL');

-- Email with consecutive dots ('..')
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user..name@example.com', @text OUT;
PRINT 'Consecutive dots -> ' + ISNULL(@text, 'NULL');

-- Email starting with a dot
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', '.user@example.com', @text OUT;
PRINT 'Leading dot -> ' + ISNULL(@text, 'NULL');

-- Email ending with a dot
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user@example.com.', @text OUT;
PRINT 'Trailing dot -> ' + ISNULL(@text, 'NULL');

-- Email with dot directly before '@'
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user.@example.com', @text OUT;
PRINT 'Dot before @ -> ' + ISNULL(@text, 'NULL');

-- Email with dot directly after '@'
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user@.example.com', @text OUT;
PRINT 'Dot after @ -> ' + ISNULL(@text, 'NULL');

-- Email with invalid characters
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user,name@example.com', @text OUT;
PRINT 'Invalid chars in Email -> ' + ISNULL(@text, 'NULL');

-- Email with 1-character TLD
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'user@example.c', @text OUT;
PRINT '1-char TLD -> ' + ISNULL(@text, 'NULL');

-- ========================
-- 4. VALID CASES (Updates ACC02)
-- ========================

-- Valid Mobile and Email (with leading/trailing spaces trimmed)
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', ' 9123456780 ', ' john.doe+tag@sub.example.co.in ', @text OUT;
PRINT 'Valid with spaces & +tag -> ' + ISNULL(@text, 'NULL');

-- Valid standard Mobile and Email
SET @text = NULL;
EXEC [dbo].[BS_Tracker_UserLogin_Credentials_Update] 'ACC02', '9123456780', 'john.doe@example.com', @text OUT;
PRINT 'Valid standard -> ' + ISNULL(@text, 'NULL');
-- PHẦN A: BẢN VẼ THIẾT KẾ KIẾN TRÚC
-- 1. Flowchart Xử lý (Sơ đồ luồng)
-- Quy trình được thiết kế để "Fail Fast" – tức là kiểm tra các điều kiện chặn ngay lập tức trước khi thực hiện bất kỳ thay đổi nào vào DB.
-- [BẮT ĐẦU] -> Nhận Patient_ID & Dept_ID.
-- [CHỐT 1] (Đỏ): Kiểm tra Trạng thái bệnh nhân. Nếu là 'Completed' -> Hủy & Báo lỗi.
-- [CHỐT 2] (Đỏ): Kiểm tra Dept_ID có tồn tại không. Nếu không -> Hủy & Báo lỗi.
-- [GỌI SUB-PROC]: Tìm giường trống tại khoa mới.
-- [CHỐT 3] (Đỏ): Nếu Sub-Proc trả về NULL (Hết giường) -> Hủy & Báo lỗi (Giữ nguyên giường cũ).
-- [THỰC THI]: Mở Transaction -> Giải phóng giường cũ -> Gán giường mới -> Khóa giường mới.
-- [KẾT THÚC] -> Trả về New_Bed_ID & "Thành công".
-- 2. Thiết kế Giao tiếp giữa 2 Procedure
-- Để hai Procedure "nói chuyện" được với nhau, chúng ta sử dụng cơ chế OUTPUT Parameter.
-- Master Procedure (sp_TransferPatient_Master): Đóng vai trò điều phối chính và quản lý Transaction.
-- Sub Procedure (sp_GetAvailableBed_Sub):
-- Tham số IN: p_DeptID (Khoa cần tìm).
-- Tham số OUT: p_BedID (Hứng ID giường trống đầu tiên tìm được).
-- Logic: Sử dụng SELECT TOP 1 ... FOR UPDATE (hoặc UPDLOCK trong SQL Server) để "xí phần" cái giường đó ngay khi vừa tìm thấy, tránh y tá khác lấy mất.
-- Logic: Sử dụng SELECT TOP 1 ... FOR UPDATE (hoặc UPDLOCK trong SQL Server) để "xí phần" cái giường đó ngay khi vừa tìm thấy, tránh y tá khác lấy mất.
-- PHẦN B: TRIỂN KHAI CODE & KIỂM THỬ
-- 1. Source Code (T-SQL)
-- Bước 1: Procedure phụ tìm giường trống
CREATE PROCEDURE sp_GetAvailableBed_Sub
    @p_DeptID INT,
    @p_AvailableBedID INT OUTPUT
AS
BEGIN
    -- Tìm giường trống đầu tiên và khóa bản ghi đó lại để chờ xử lý
    SELECT TOP 1 @p_AvailableBedID = BedID
    FROM Beds WITH (UPDLOCK, ROWLOCK)
    WHERE DeptID = @p_DeptID AND IsOccupied = 0;
END;
-- Bước 2: Procedure chính điều phối chuyển khoa
CREATE PROCEDURE sp_TransferPatient_Master
    @p_PatientID INT,
    @p_TargetDeptID INT,
    @p_NewBedID INT OUTPUT,
    @p_StatusMsg NVARCHAR(255) OUTPUT
AS
BEGIN
    DECLARE @CurrentBedID INT;
    DECLARE @PatientStatus NVARCHAR(20);
    DECLARE @DeptName NVARCHAR(100);

    BEGIN TRY
        BEGIN TRANSACTION;

        -- 1. Kiểm tra trạng thái bệnh nhân (Bẫy dữ liệu)
        SELECT @PatientStatus = Status, @CurrentBedID = CurrentBedID 
        FROM Patients WHERE PatientID = @p_PatientID;

        IF @PatientStatus = 'Completed'
        BEGIN
            SET @p_StatusMsg = N'Lỗi: Bệnh nhân đã xuất viện, không thể chuyển khoa';
            ROLLBACK; RETURN;
        END

        -- 2. Kiểm tra khoa tồn tại
        SELECT @DeptName = DeptName FROM Departments WHERE DeptID = @p_TargetDeptID;
        IF @DeptName IS NULL
        BEGIN
            SET @p_StatusMsg = N'Lỗi: Khoa đích không tồn tại';
            ROLLBACK; RETURN;
        END

        -- 3. Gọi Sub-Proc để tìm giường (Giao tiếp IN/OUT)
        EXEC sp_GetAvailableBed_Sub @p_TargetDeptID, @p_NewBedID OUTPUT;

        -- 4. Bẫy Overbooking
        IF @p_NewBedID IS NULL
        BEGIN
            SET @p_StatusMsg = N'Từ chối: Khoa ' + @DeptName + N' đã hết giường';
            ROLLBACK; RETURN;
        END

        -- 5. Thực hiện điều phối (Logic 1 chạm)
        -- Giải phóng giường cũ
        UPDATE Beds SET IsOccupied = 0 WHERE BedID = @CurrentBedID;
        
        -- Cập nhật thông tin bệnh nhân
        UPDATE Patients SET CurrentBedID = @p_NewBedID, DeptID = @p_TargetDeptID 
        WHERE PatientID = @p_PatientID;

        -- Khóa giường mới
        UPDATE Beds SET IsOccupied = 1 WHERE BedID = @p_NewBedID;

        COMMIT;
        SET @p_StatusMsg = N'Thành công: Đã chuyển bệnh nhân đến giường ' + CAST(@p_NewBedID AS VARCHAR);
        
    END TRY
    BEGIN CATCH
        IF @@TRANCOUNT > 0 ROLLBACK;
        SET @p_StatusMsg = N'Lỗi hệ thống: ' + ERROR_MESSAGE();
    END CATCH
END;
-- 2. Kịch bản Nghiệm thu (Test Cases)
DECLARE @OutBedID INT, @OutMsg NVARCHAR(255);

-- Case 1: Chuyển khoa thành công (Dữ liệu chuẩn)
EXEC sp_TransferPatient_Master 1, 10, @OutBedID OUTPUT, @OutMsg OUTPUT;
PRINT @OutMsg;

-- Case 2: Bẫy hết giường trống (Giả định Khoa 20 đã đầy)
EXEC sp_TransferPatient_Master 2, 20, @OutBedID OUTPUT, @OutMsg OUTPUT;
PRINT @OutMsg;

-- Case 3: Bẫy bệnh nhân đã xuất viện (Trạng thái 'Completed')
EXEC sp_TransferPatient_Master 3, 10, @OutBedID OUTPUT, @OutMsg OUTPUT;
PRINT @OutMsg;

-- Case 4: Chuyển vào Khoa không tồn tại (DeptID = 999)
EXEC sp_TransferPatient_Master 1, 999, @OutBedID OUTPUT, @OutMsg OUTPUT;
PRINT @OutMsg;
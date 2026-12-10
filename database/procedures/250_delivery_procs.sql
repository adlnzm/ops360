-- Errors: 50801 order not found | 50802 delivery already exists for the order
CREATE OR ALTER PROCEDURE logi.usp_CreateDelivery @OrderId bigint, @DeliveryId bigint = NULL OUTPUT
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    DECLARE @Promised datetime2(0) = (SELECT PromisedDeliveryAt FROM logi.Orders WHERE OrderId = @OrderId);
    IF @Promised IS NULL THROW 50801, N'Order not found.', 1;
    IF EXISTS (SELECT 1 FROM logi.Deliveries WHERE OrderId = @OrderId) THROW 50802, N'A delivery already exists for this order.', 1;
    INSERT logi.Deliveries (OrderId, PromisedAt) VALUES (@OrderId, @Promised);
    SET @DeliveryId = SCOPE_IDENTITY();
END;
GO
-- Errors: 50811 delivery not found | 50812 driver invalid | 50813 delivery already final | 50814 time precedes previous event/assignment
CREATE OR ALTER PROCEDURE logi.usp_AssignDriver @DeliveryId bigint, @DriverEmployeeId int, @AssignedByEmployeeId int = NULL, @AtUtc datetime2(0) = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @AtUtc IS NULL SET @AtUtc = sla.fn_NowUtc();
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_AssignDriver; END
        DECLARE @St varchar(20), @Cur bigint, @CurAt datetime2(0), @LastEvt datetime2(0);
        SELECT @St = DeliveryStatus FROM logi.Deliveries WITH (UPDLOCK, ROWLOCK) WHERE DeliveryId = @DeliveryId;
        IF @St IS NULL THROW 50811, N'Delivery not found.', 1;
        IF @St IN ('DELIVERED','RETURNED') THROW 50813, N'Delivery is already final.', 1;
        IF NOT EXISTS (SELECT 1 FROM ops.Employees WHERE EmployeeId = @DriverEmployeeId AND IsActive = 1 AND RoleCode = 'DRIVER') THROW 50812, N'Driver not found, inactive, or not a driver.', 1;
        SELECT @Cur = DeliveryAssignmentId, @CurAt = AssignedAt FROM logi.DeliveryAssignments WHERE DeliveryId = @DeliveryId AND UnassignedAt IS NULL;
        SELECT @LastEvt = MAX(EventAt) FROM logi.DeliveryEvents WHERE DeliveryId = @DeliveryId;
        IF @AtUtc < ISNULL(@CurAt, '19000101') OR @AtUtc < ISNULL(@LastEvt, '19000101') THROW 50814, N'Assignment time precedes an earlier assignment or event.', 1;
        IF @Cur IS NOT NULL UPDATE logi.DeliveryAssignments SET UnassignedAt = @AtUtc WHERE DeliveryAssignmentId = @Cur;
        INSERT logi.DeliveryAssignments (DeliveryId, DriverEmployeeId, AssignedAt) VALUES (@DeliveryId, @DriverEmployeeId, @AtUtc);
        IF @St = 'PENDING'
        BEGIN
            UPDATE logi.Deliveries SET DeliveryStatus = 'ASSIGNED' WHERE DeliveryId = @DeliveryId;
            INSERT logi.DeliveryEvents (DeliveryId, EventType, EventAt, RecordedByEmployeeId) VALUES (@DeliveryId, 'ASSIGNED', @AtUtc, @AssignedByEmployeeId);
        END
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_AssignDriver;
        THROW;
    END CATCH
END;
GO
-- State machine: ASSIGNED -> OUT_FOR_DELIVERY -> DELIVERED | FAILED ; FAILED -> OUT_FOR_DELIVERY (retry) | RETURNED
-- (ASSIGNED is produced only by usp_AssignDriver.)
-- Errors: 50821 not found | 50822 invalid transition | 50823 failure notes required | 50824 event not after previous event | 50825 no driver assigned
CREATE OR ALTER PROCEDURE logi.usp_RecordDeliveryEvent
    @DeliveryId bigint, @EventType varchar(20), @EventAtUtc datetime2(0) = NULL, @Notes nvarchar(500) = NULL, @RecordedByEmployeeId int = NULL
AS
BEGIN
    SET NOCOUNT ON; SET XACT_ABORT ON;
    IF @EventAtUtc IS NULL SET @EventAtUtc = sla.fn_NowUtc();
    DECLARE @Owns bit = CASE WHEN @@TRANCOUNT = 0 THEN 1 ELSE 0 END;
    BEGIN TRY
        IF @Owns = 1 BEGIN BEGIN TRAN; END ELSE BEGIN SAVE TRAN sp_DelEvent; END
        DECLARE @St varchar(20), @OrderId bigint, @Last datetime2(0);
        SELECT @St = DeliveryStatus, @OrderId = OrderId FROM logi.Deliveries WITH (UPDLOCK, ROWLOCK) WHERE DeliveryId = @DeliveryId;
        IF @St IS NULL THROW 50821, N'Delivery not found.', 1;
        IF NOT ((@St = 'ASSIGNED' AND @EventType = 'OUT_FOR_DELIVERY') OR (@St = 'OUT_FOR_DELIVERY' AND @EventType IN ('DELIVERED','FAILED'))
             OR (@St = 'FAILED' AND @EventType IN ('OUT_FOR_DELIVERY','RETURNED')))
            THROW 50822, N'This delivery event is not allowed in the current delivery status.', 1;
        IF @EventType = 'FAILED' AND (@Notes IS NULL OR LEN(LTRIM(RTRIM(@Notes))) = 0) THROW 50823, N'A failure reason is required.', 1;
        IF @EventType = 'OUT_FOR_DELIVERY' AND NOT EXISTS (SELECT 1 FROM logi.DeliveryAssignments WHERE DeliveryId = @DeliveryId AND UnassignedAt IS NULL) THROW 50825, N'A driver must be assigned first.', 1;
        SELECT @Last = MAX(EventAt) FROM logi.DeliveryEvents WHERE DeliveryId = @DeliveryId;
        IF @Last IS NOT NULL AND @EventAtUtc < @Last THROW 50824, N'Event time precedes the previous delivery event.', 1;

        INSERT logi.DeliveryEvents (DeliveryId, EventType, EventAt, Notes, RecordedByEmployeeId) VALUES (@DeliveryId, @EventType, @EventAtUtc, @Notes, @RecordedByEmployeeId);
        UPDATE logi.Deliveries
        SET DeliveryStatus = @EventType,
            DeliveredAt   = CASE WHEN @EventType = 'DELIVERED' THEN @EventAtUtc ELSE DeliveredAt END,
            AttemptCount  = AttemptCount + CASE WHEN @EventType = 'OUT_FOR_DELIVERY' THEN 1 ELSE 0 END,
            FailureReason = CASE WHEN @EventType = 'FAILED' THEN @Notes ELSE FailureReason END
        WHERE DeliveryId = @DeliveryId;
        UPDATE logi.Orders SET OrderStatus = CASE @EventType WHEN 'OUT_FOR_DELIVERY' THEN 'DISPATCHED' WHEN 'DELIVERED' THEN 'DELIVERED'
                                                           WHEN 'FAILED' THEN 'FAILED' WHEN 'RETURNED' THEN 'RETURNED' ELSE OrderStatus END
        WHERE OrderId = @OrderId;
        IF @Owns = 1 COMMIT;
    END TRY
    BEGIN CATCH
        IF @Owns = 1 BEGIN IF @@TRANCOUNT > 0 ROLLBACK; END
        ELSE IF XACT_STATE() = 1 ROLLBACK TRAN sp_DelEvent;
        THROW;
    END CATCH
END;
GO

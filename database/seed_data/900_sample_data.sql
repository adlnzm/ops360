-- DEVELOPMENT ONLY sample data (fictional). Needed by the tests (CUST-0001) and the demo.
INSERT crm.Customers (CustomerNumber, FullName, Phone, Email)
SELECT v.a, v.b, v.c, v.d FROM (VALUES ('CUST-0001',N'Test Customer One','+97455500001','customer1@example.test'),('CUST-0002',N'Test Customer Two','+97455500002','customer2@example.test')) v(a,b,c,d)
WHERE NOT EXISTS (SELECT 1 FROM crm.Customers c WHERE c.CustomerNumber = v.a);
INSERT logi.Merchants (MerchantCode, MerchantName)
SELECT v.a, v.b FROM (VALUES ('MER-0001',N'Sample Merchant A'),('MER-0002',N'Sample Merchant B')) v(a,b)
WHERE NOT EXISTS (SELECT 1 FROM logi.Merchants m WHERE m.MerchantCode = v.a);
GO

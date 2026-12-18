# جسر oEcole3 → Supabase (وصولات Berrah School)

برنامج المدرسة **oEcole3 (OptimIT)** يحفظ بياناته في SQL Server على حاسوب المدرسة:

- الخادم: `.\CORE3` — القاعدة: `OECOLE` + السنة (`OECOLE2027` حاليًا، تُقرأ من `D:\OptimIT\LOGICIEL\oEcole3\network.ini`)
- جدول المدفوعات: `PaiementStudent` (التاريخ، الاسم، الفوج `FullGroupe`، المبلغ `Montant`، رقم الوصل `Reference`، رقم الجولة `RotationNumber`)

الجسر **يقرأ فقط** (SELECT)، ولا يعدّل أي شيء في البرنامج. كل دقيقتين يرسل قائمة «التأخر في الدفع» (NMRetardStudentView) إلى `school_arrears`، ثم وصولات آخر 60 يومًا إلى
الجدول `school_receipts_registry` عبر الدالة `bridge_push_receipts` (مفتاح سرّي خاص بالحاسوب).

## التثبيت (مرة واحدة)
1. في Supabase › SQL Editor شغّل بالترتيب: `sql/school_receipts_registry.sql` ثم `sql/school_arrears.sql` ثم `sql/school_receipts_auto.sql`.
   القاعدة: يُفتح الاشتراك تلقائيًا إذا وُجد رقم الوصل في oEcole بنفس الفوج ولم يكن التلميذ في قائمة التأخر في الدفع.
2. على حاسوب المدرسة، في مجلد الجسر:
   ```
   powershell -ExecutionPolicy Bypass -File install.ps1
   ```
   ينشئ `bridge.config.json` ومفتاحًا سريًا، ويطبع سطر SQL (محفوظ أيضًا في `register-token.sql`) — شغّله في SQL Editor.
3. تجربة دون إرسال: `powershell -ExecutionPolicy Bypass -File oecole-bridge.ps1 -Inspect`
   (يعرض القاعدة والأعمدة وآخر 10 وصولات وأسماء الأفواج). `-Export` يحفظها في `receipts.csv`.
4. إذا اختلف اسم الفوج في oEcole عن اسمه في المنصة، أضف سطرًا في `school_group_map`:
   ```sql
   insert into public.school_group_map(oecole_group, platform_group) values ('اسم الفوج في oEcole', 'الثالثة ثانوي physique A');
   ```

## الفتح الآلي بالهاتف (دون طلب من التلميذ)
شغّل مرة واحدة `sql/school_auto_phone.sql` في SQL Editor، وانسخ `oecole-bridge.ps1` الجديد إلى مجلد الجسر.
عند كل مزامنة: كل دفعة في oEcole يُفتح بها اشتراك الحساب الذي رقم هاتفه = هاتف التلميذ (أو هاتف وليّه إن كان حسابًا واحدًا فقط)، حتى نهاية الجولة المدفوعة.
لا يُفتح شيء إذا كان التلميذ في قائمة التأخر. التقرير: `select * from public.school_auto_opens_report;`
(`no_account` = لا حساب بهذا الهاتف، `ambiguous` = هاتف الولي مشترك بين عدة حسابات).

إذا رفض SQL Server الدخول بحساب ويندوز، ضع `sqlUser` و `sqlPassword` في `bridge.config.json`.
السجلّ في `logs\bridge-YYYY-MM.log`.

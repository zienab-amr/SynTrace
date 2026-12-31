"""Synthetic design review. Speaker order cycles across three independently consented microphones."""
import subprocess
import sys
from pathlib import Path

TEXT = """خلينا نبدأ بمشكلة الدفع، عندنا عميل رجع للتطبيق بعد ما الشبكة قطعت وهو مش عارف العملية نجحت ولا لأ.|A checkout can stay pending even when the bank has already received a request. The customer may press pay again on a second device.
في التسجيل اللي قدامنا نفس الطلب اتبعت مرتين في أقل من ثانية، والموبايل عرض رسالتين مختلفتين لنفس العميل.|The application received a gateway timeout before the confirmation webhook arrived. There was only one cart and one order number.
فيه اختيارين بعد ما الوقت يخلص ومحتاجين نعرف العميل شايف أنهي واحد مناسب خصوصا للمبالغ الكبيرة.|I am not sure whether to retry the payment automatically or wait for a manual retry after a timeout.
خلونا نفصل إعادة الطلب عن إعادة الخصم، لو الرسالة ضاعت بعد الحفظ يبقى عندنا نتيجة محفوظة بالفعل.|The API should return the previous receipt for a duplicate payment request. We need one stable idempotency key per order.
بالضبط، لازم الزرار يتقفل مؤقتاً بس ده لوحده مش هيضمن منع التكرار لو اتفتح حساب واحد من جهازين.|The database needs a unique constraint on the tenant and the request key. Concurrent inserts should return the same payment identifier.
افترض إن حد بعت نفس الرقم لكن غير قيمة الفاتورة بعد تعديل السلة، ده هيبقى تعارض مش إعادة طبيعية للطلب.|We agreed that a different amount under the same key must return a conflict response. Do not charge the card a second time.
طيب لو السيرفر وقع بعد نجاح البنك وقبل ما نحفظ الإيصال، عايزين نعرف نعرض إيه للمستخدم واسترجاع الحالة هيتم إزاي.|The worker can reconcile pending payments with the provider. We should avoid claiming success when the outcome is unknown.
وعندنا موضوع الإشعارات، فريق التشغيل محتاج يعرف لو فيه مدفوعات لسه معلقة من غير ما يتابع لوحة التحكم طول الوقت.|The backend must automatically email reconciliation reports. The operations team has not agreed on all delivery details.
أنا سمعت إننا عملنا ده من الأسبوع اللي فات، بس ملقتش نسخة من الموافقة في سجل التسليم أو أي دليل على التجربة.|You already deployed the Flutter payment screen to production last week. Can someone show the release record for that build?
إحنا لسه بنختبر نسخة داخلية، خلونا نرجع للبيانات الأول قبل ما نسجل أي كلام عن الإصدار النهائي.|That release claim is unconfirmed. Only the staging build appears in our notes, and the production rollout is still waiting for review.
بالنسبة لتسجيل الدخول، الناس اللي بتسيب صفحة الدفع مفتوحة بتشتكي إن الجلسة بتخلص قبل تأكيد العملية عند البنك.|Access tokens must now expire after sixty minutes. I want to check whether that change affects every customer or only the test group.
أنا فاكرة إن في المستند القديم المدة كانت ربع ساعة، مينفعش نمدها من غير موافقة واضحة من مسؤول الصلاحيات.|The approved limit is fifteen minutes. The proposed extension is still under discussion, so keep the existing limit until we hear back.
وبالمناسبة، موضوع الدخول بحساب الشركة مأثر على ظهور التقارير برضه، محتاجين نراجع النقطة اللي ماخلصناهاش قبل كده.|Let us revisit the open question about single sign-on providers from our earlier meeting. Some merchants use a corporate identity service.
بالنسبة للشركات المختلفة، الموظف لازم يشوف الطلبات الخاصة بشركته بس حتى لو عنده دور إداري في شركة تانية.|The report endpoint must check project membership before reading any rows. A request from another tenant must be denied without returning customer information.
فيه حالة كمان لما نغير الصلاحية والشاشة لسه مفتوحة، بيانات التقرير القديم بتفضل ظاهرة لحد ما نعمل تحديث يدوي.|When access is revoked, clear the cached report immediately and ignore responses that were sent before the role change. Include this case in the mobile tests.
خلي بالك من التخزين على الموبايل، لو المستخدم خرج وبعدها حد تاني دخل بنفس الجهاز مينفعش يشوف حالة الطلب اللي قبله.|The cache key must include the account and the organization. Sign out should remove local copies of pending payment receipts from the previous session.
هننقل البيانات نهاية الأسبوع حسب الاقتراح اللي اتبعت، بس معندناش وقت كفاية لنجرب الاسترجاع لو حصلت أي مشكلة.|We only have ten minutes to migrate a two terabyte database without backups or downtime. The old and new versions share the same payment table.
أنا معترضة على النقل دلوقتي، لازم نتأكد إن نسخة الاسترجاع سليمة ونجربها على بيانات اختبار قبل أي تغيير في الإنتاج.|We rejected the immediate migration. First restore a snapshot into a separate test database and compare row counts and balances across merchant accounts.
طيب بالنسبة لبناء الفهرس، لو خد قفل طويل ممكن يمنع تسجيل طلبات جديدة، وده هيأثر على أكتر من خدمة في نفس الوقت.|An online index build is an option when supported. Please measure blocking time and transaction log growth before choosing a maintenance window.
نورا هتراجع خطوات الاسترجاع يوم الخميس وتبعت النتيجة للفريق بعد مطابقة مجموع العمليات الناجحة والمرفوضة في النسختين.|Nora will test database recovery on Thursday. The check passes only if the restored balances and the original balances match for every merchant.
بالنسبة للطابور، لو العامل استقبل رسالة وقفل قبل التأكيد، الرسالة هترجع تاني وممكن يطلع عندنا إيصال مكرر.|Rabbit MQ may deliver the same event more than once. The consumer needs to record the event identifier before acknowledging a successful delivery.
طيب لو نفس الرسالة حصل فيها خطأ أكتر من مرة، مش عايزين طابور الطلبات كلها يقف بسبب رسالة واحدة بايظة.|After three unsuccessful attempts, move the failed event to a dead letter queue. Keep the original request identifier so support can trace the incident.
خليني أصحح آخر نقطة، عدد المحاولات ده كان اقتراح مبدئي واتعدل لما راجعنا حدود مزود خدمة الدفع.|We agreed to use two attempts instead of three for failed notifications. This limit is for notifications only, not for charging a payment.
خدمة الدفع أحيانا بتبعت تأكيد قبل ما الطلب الأصلي يخلص، لازم نفكر في ترتيب الأحداث بدل ما نعتمد على وقت الوصول.|An older pending event must never replace a settled payment. Use a monotonic version number and store the most recent accepted version with each order.
في المكالمة اللي فاتت حد قال إن إرسال التنبيهات خلص واتراجع، بس مفيش أي حالة ناجحة مسجلة لما يكون الجهاز مقفول.|The push notification feature was supposedly completed last month. We still need evidence for background delivery after the device reconnects to the network.
عندي نقطة في واجهة التطبيق، لما الاتصال بيرجع كل الإشعارات بتظهر مرة واحدة حتى لو الحالة النهائية وصلت قبلها.|On reconnect the Flutter client should request the latest order state. Signal R events may arrive out of order and may be repeated during recovery.
لو المستخدم عدل السلة وهو فاصل الإنترنت، وبعدها رجع الاتصال، الأسعار ممكن تكون اتغيرت، مين هيقرر نتعامل مع الفرق إزاي.|Should we ask the customer to accept the updated price or cancel the pending checkout? I am unsure which behavior the client wants for offline edits.
الأرقام المالية مهمة خصوصا الفواتير اللي فيها خصم وضريبة على أكتر من بند، في فرق قرش ظهر في تقرير التسوية.|The mobile screen currently rounds each line while the server rounds the final total. Compare both approaches using three items and a percentage discount.
اتفقنا إن الحساب النهائي يكون على السيرفر، ونستخدم أصغر وحدة للعملة علشان منعرضش رقم مختلف عن اللي اتخصم.|The backend must calculate totals in minor currency units. Flutter must display the amount from the final receipt without recalculating local tax or discounts.
فيه طلب من فريق الحسابات لتنزيل التقرير، محتاجين نعرف الحجم المتوقع ونعمل حدود علشان الطلب الكبير ميعطلش التطبيق.|We agreed to provide a downloadable reconciliation report in PDF format for the finance team. The report should include settled payments and refunds.
بالنسبة للتصدير بصيغ تانية العميل لسه ماوافقش، فخلونا نركز على التقرير الأساسي في المرحلة الحالية وبعدين نرجع للباقي.|Spreadsheet export is out of scope. The finance team still needs the approved document to show the transaction date in the merchant's time zone.
محتاجين نراجع التوقيت وقت تغيير الساعة، لو اليوم زاد ساعة أو نقص ساعة ممكن نفقد معاملات في بداية اليوم أو آخره.|Store the event time in universal time and convert it only when displaying the report. The date filter should use a half open interval.
لو العميل طلب تقرير قديم وبعدها اتغيرت صلاحياته قبل ما الملف يجهز، الرابط المباشر ممكن يفضل شغال ودي مشكلة.|A completed report requires a fresh authorization check on download. The download link must expire after five minutes and cannot be used across companies.
نرجع للأداء، فيه ضغط متوقع أول يوم في الشهر لما الشركات كلها بتطلب نفس التقرير مع بداية الشغل في نفس التوقيت.|During the load test simulate two hundred concurrent report requests. Measure the ninety fifth percentile separately for cached results and newly generated reports.
لو اعتمدنا على التخزين المؤقت لكل حاجة الميزانية هتزيد، خلونا نحدد الأول إيه اللي بيتكرر فعلا وإيه لازم يتجاب من المصدر.|The report cache should be invalidated after a refund settles. A customer must never see the previous balance as the final amount after a successful refund.
الاسترجاع الجزئي ممكن يحصل أكتر من مرة على نفس الطلب، كل عملية ليها سبب مختلف ولازم نمنع إن الإجمالي يعدي المبلغ الأصلي.|The sum of successful refunds must not exceed the settled amount. Two simultaneous requests for the last remaining balance must produce at most one successful refund.
في نقطة لسه محتاجة قرار، لو البنك رجع نتيجة مؤقتة هل نبلغ التاجر دلوقتي ولا نستنى النتيجة النهائية عشان منعملش ارتباك.|I am not sure whether the merchant needs an immediate refund notification or a single message after final settlement. Ask before choosing either option.
اتفقنا إن مراجعة السجلات هتكون على بيئة الاختبار، مش عايزين معلومات دفع حساسة تظهر في رسالة خطأ أو تقرير تشخيص.|Application logs must contain a correlation identifier and the current processing stage. Never include a full card number, access token or customer phone number.
عاوزين نعرف إمتى نوقف الإصدار لو حصلت زيادة مفاجئة في نسبة الفشل، خصوصا لو ده حصل في شركة واحدة بس من الشركات.|The release dashboard should display errors by tenant and provider. Alert the on call engineer when the failure rate exceeds two percent for five consecutive minutes.
قبل ما نخلص، لو النشر حصل من الموبايل والرد ضاع بعد ما التذكرة اتعملت، عندنا احتمال تتعمل تذكرة ثانية بالغلط.|We agreed that a lost response after Jira publication must trigger a status check. The Flutter application must not resend the same approved task automatically.
مهم جدا نجرب ده على طلب واحد ونراجع سجل النشر، لو رجعنا نفس الحالة مرتين المفروض تفضل مرتبطة بنفس رقم التذكرة.|The acceptance test should interrupt the connection after the first successful write. Synchronizing the approved draft twice must still return exactly one Jira issue.
آخر حاجة عايزة أتأكد إن القرارات الواضحة اتفصلت عن الأسئلة المفتوحة، ومفيش تغيير على بيئة التشغيل قبل المراجعة النهائية.|Keep production deployment on hold. Confirm the unresolved choices with the client and review the accepted payment requirements before assigning any implementation work.""".splitlines()
SPEECH = [tuple(s.split('|')) for s in TEXT]
assert len(SPEECH) == 42 and all(len(t) == 2 for t in SPEECH)


def prepare(folder):
    from mixed import VOICE, normalize_voice
    import math
    for i, pair in enumerate(SPEECH):
        chunks = []
        for voice, text in zip([VOICE, 'lessac'], pair, strict=True):
            subprocess.run([sys.executable, '-m', 'piper', '-m', voice+'.onnx', '--noise-scale','0',
                '--noise-w-scale','0','-f','long.wav'], cwd=folder, input=text, text=True,
                check=True, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL)
            raw = subprocess.check_output(['ffmpeg','-nostdin','-loglevel','error','-i','long.wav',
                '-ac','1','-ar','16000','-f','s16le','-'],cwd=folder)
            chunks.append(normalize_voice(raw))
        pcm = bytes(4800).join(chunks)
        speed = len(pcm)/32000/(15.6 + (i % 4)*.55)
        if not .25 < speed < 4:
            raise ValueError(('check pace', i, speed))
        data = subprocess.check_output(['ffmpeg','-nostdin','-loglevel','error','-f','s16le',
            '-ar','16000','-ac','1','-i','-','-af',f'atempo={math.sqrt(speed):.6f},atempo={math.sqrt(speed):.6f}','-f','s16le','-'],input=pcm)
        if not 15*32000 < len(data) < 18*32000:
            raise ValueError(('check duration',i,len(data)))
        (folder / f'long-{i}.pcm').write_bytes(data)
        if i%6 == 5:
            print('LAB prepared turns',i+1,flush=True)


if __name__ == '__main__':
    sys.path.insert(0,str(Path(__file__).resolve().parent))
    prepare(Path(sys.argv[1]).resolve())

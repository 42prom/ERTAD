export default function AccountDeletion() {
  return (
    <main className="min-h-screen bg-[var(--background)] text-[var(--text)] px-4 py-10">
      <div className="mx-auto max-w-3xl rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-6 sm:p-10 space-y-6 shadow-sm">
        <header className="border-b border-[var(--border)] pb-5 space-y-2">
          <p className="text-xs font-semibold uppercase tracking-wider text-primary-600">
            ERTAD · ge.ertad.mobile · test.ertad
          </p>
          <h1 className="text-2xl sm:text-3xl font-bold">
            ანგარიშისა და მონაცემების წაშლა / Account &amp; Data Deletion
          </h1>
          <p className="text-sm text-[var(--muted)]">
            კონტაქტი / Contact: nake.manages@gmail.com
          </p>
        </header>

        <section className="space-y-3 text-sm leading-relaxed">
          <h2 className="text-lg font-semibold">როგორ წაშალოთ ანგარიში / How to Request Deletion</h2>
          <ol className="list-decimal pl-5 space-y-2">
            <li>
              <strong>აპლიკაციიდან / In-App:</strong> გახსენით <em>პროფილი და კონფიდენციალურობა</em>{' '}
              (Profile &amp; Privacy) და გამოიყენეთ ანგარიშის დახურვის/გასვლის ფუნქცია.
            </li>
            <li>
              <strong>ელფოსტით / By Email:</strong> გამოგზავნეთ წერილი მისამართზე{' '}
              <a href="mailto:nake.manages@gmail.com" className="text-primary-600 underline">
                nake.manages@gmail.com
              </a>{' '}
              იმ Google ელფოსტით, რომლითაც ხართ რეგისტრირებული <code>test.ertad</code>-ში (Subject:{' '}
              <code>ERTAD Account Deletion</code>).
            </li>
          </ol>
        </section>

        <section className="space-y-3 text-sm leading-relaxed">
          <h2 className="text-lg font-semibold">რა იშლება / What Is Deleted</h2>
          <p>
            მოთხოვნის დადასტურებიდან 7 დღის ვადაში იშლება პროფილის მონაცემები, მიბმული Google
            ანგარიშები, ტელეფონის ნომერი, FCM Push ტოკენები, აქტიური სესიები და ბიომეტრიული
            დოკუმენტური არქივი. მხოლოდ ანონიმიზებული სისტემური აუდიტის ჩანაწერები შეიძლება დარჩეს
            კენჭისყრების მთლიანობის დასაცავად.
          </p>
          <p className="text-[var(--muted)]">
            Within 7 days of verification, your profile, linked Google accounts, phone number, FCM
            push tokens, active sessions, and identity verification media are deleted. Privacy
            policy:{' '}
            <a href="/privacy" className="text-primary-600 underline">
              /privacy
            </a>
            .
          </p>
        </section>
      </div>
    </main>
  );
}

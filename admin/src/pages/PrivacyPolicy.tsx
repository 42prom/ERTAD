export default function PrivacyPolicy() {
  return (
    <main className="min-h-screen bg-[var(--background)] text-[var(--text)] px-4 py-10">
      <div className="mx-auto max-w-3xl rounded-2xl border border-[var(--border)] bg-[var(--surface)] p-6 sm:p-10 space-y-6 shadow-sm">
        <header className="border-b border-[var(--border)] pb-5 space-y-2">
          <p className="text-xs font-semibold uppercase tracking-wider text-primary-600">
            ERTAD · ge.ertad.mobile · test.ertad
          </p>
          <h1 className="text-2xl sm:text-3xl font-bold">
            კონფიდენციალურობის პოლიტიკა / Privacy Policy
          </h1>
          <p className="text-sm text-[var(--muted)]">
            ძალაშია / Effective date: 2026-12-15 · კონტაქტი / Contact: nake.manages@gmail.com
          </p>
        </header>

        <section className="space-y-3 text-sm leading-relaxed">
          <h2 className="text-lg font-semibold">1. რა მონაცემებს ვამუშავებთ / Data We Collect</h2>
          <p>
            <strong>ქართული:</strong> ERTAD (<code>ge.ertad.mobile</code>, სატესტო აპლიკაცია{' '}
            <code>test.ertad</code>) ამუშავებს მხოლოდ სერვისის ფუნქციონირებისთვის აუცილებელ
            მონაცემებს: Google Sign-In (OIDC) ავტორიზაციისას მიღებულ ელფოსტასა და ანგარიშის
            იდენტიფიკატორს, მომხმარებლის მიერ ნებაყოფლობით შეყვანილ პროფილის/ტელეფონის მონაცემებს,
            მოწყობილობის Push შეტყობინებების ტოკენს (FCM) და სურვილისამებრ eID/NFC და ბიომეტრიული
            ვერიფიკაციის დაშიფრულ მტკიცებულებებს.
          </p>
          <p className="text-[var(--muted)]">
            <strong>English:</strong> ERTAD (<code>ge.ertad.mobile</code>, test build{' '}
            <code>test.ertad</code>) processes only data required to operate community governance
            and participation features: Google Sign-In (OIDC) email and account subject identifier,
            user-provided profile/contact fields, Firebase Cloud Messaging (FCM) device push tokens,
            and optional encrypted eID/NFC and liveness verification artifacts submitted by the user.
          </p>
        </section>

        <section className="space-y-3 text-sm leading-relaxed">
          <h2 className="text-lg font-semibold">
            2. როგორ ვიყენებთ მონაცემებს / How We Use &amp; Protect Data
          </h2>
          <ul className="list-disc pl-5 space-y-1.5">
            <li>
              ავტორიზაცია, ორგანიზაციის/ჯგუფის წევრობის მართვა, კენჭისყრები, დავალებები და
              შეტყობინებები (Authentication, group membership, voting, tasks, and push alerts).
            </li>
            <li>
              მოწყობილობის უსაფრთხოების შემოწმება Google Play Integrity API-ის მეშვეობით (Device
              integrity verification via Google Play Integrity API).
            </li>
            <li>
              მონაცემები იგზავნება HTTPS/TLS-ით და მგრძნობიარე ველები ინახება დაშიფრულად
              (AES-256-GCM / HKDF). მონაცემები არ იყიდება და არ გადაეცემა მესამე პირებს რეკლამისთვის.
            </li>
          </ul>
        </section>

        <section className="space-y-3 text-sm leading-relaxed">
          <h2 className="text-lg font-semibold">
            3. შენახვა და წაშლა / Retention &amp; Account Deletion
          </h2>
          <p>
            <strong>ქართული:</strong> ანგარიშისა და პერსონალური მონაცემების წაშლა შესაძლებელია
            უშუალოდ აპლიკაციიდან ან მოთხოვნით გვერდზე{' '}
            <a href="/account-deletion" className="text-primary-600 underline">
              /account-deletion
            </a>{' '}
            და ელფოსტაზე <code>nake.manages@gmail.com</code>.
          </p>
          <p className="text-[var(--muted)]">
            <strong>English:</strong> Users may request full account and personal data deletion
            in-app or via{' '}
            <a href="/account-deletion" className="text-primary-600 underline">
              /account-deletion
            </a>{' '}
            and <code>nake.manages@gmail.com</code>. Security audit records required for governance
            integrity are retained in minimized non-personal form where legally/operationally required.
          </p>
        </section>
      </div>
    </main>
  );
}

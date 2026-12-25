import type { AppHandoffDescription } from "@monoptah/protocol";
import { useQuery } from "@tanstack/react-query";
import { useState } from "react";
import { apiFetch, isApiError } from "@/features/accounts/api";
import { GENERIC_ERROR, NETWORK_ERROR, rateLimitedMessage, UNSUPPORTED_ERROR } from "@/features/accounts/authCopy";
import { endpoints } from "@/features/accounts/endpoints";
import { fingerprintLines } from "@/features/accounts/pair/fingerprint";
import { safeLabel } from "@/features/accounts/pair/untrusted";
import { getPasskey, passkeysSupported } from "@/features/accounts/webauthn";
import { AuthLayout } from "@/ui/AuthLayout";
import { Button } from "@/ui/button";
import { DelayedSpinner } from "@/ui/DelayedSpinner";
import { Icon } from "@/ui/Icon";
import { Notice } from "@/ui/Notice";
import { PageHeader } from "@/ui/PageHeader";
import { SettingsCard, SettingsRow } from "@/ui/SettingsCard";
import { callbackUrl, navigation, type HandoffResult } from "./callback";
import { handoffLink, type HandoffLink } from "./fragment";

function errorMessage(error: unknown): string {
  if (isApiError(error, "network")) return NETWORK_ERROR;
  if (isApiError(error, "rate_limited")) return rateLimitedMessage(error.retryAfter);
  if (isApiError(error, "unauthorized")) return "That passkey was not recognised. Try again.";
  if (isApiError(error, "forbidden")) return "That passkey belongs to another account. Use the account the app is signed in to.";
  if (isApiError(error, "blocked")) return "This account cannot sign in.";
  return GENERIC_ERROR;
}

/** `/authorize`: names what an app on this phone asks for and confirms it with a passkey. It never has a session. */
export function AuthorizeScreen() {
  const link = handoffLink();
  return link ? <Request link={link} /> : <Gone title="Open this page from the app" text="This page confirms a request of the zptah iPhone app. Start in the app." />;
}

function Gone({ title, text, onLeave }: { title: string; text: string; onLeave?: () => void }) {
  return (
    <AuthLayout>
      <PageHeader size="display" title={title} description={text} />
      {onLeave ? (
        <Button type="button" size="lg" className="w-full" onClick={onLeave}>
          Back to the app
        </Button>
      ) : null}
    </AuthLayout>
  );
}

function Request({ link }: { link: HandoffLink }) {
  const [busy, setBusy] = useState(false);
  const [error, setError] = useState<string | null>(null);
  const [ended, setEnded] = useState(false);
  const [approved, setApproved] = useState<string | null>(null);
  // The key does not hold the request: query keys end up in developer tools and caches.
  const request = useQuery({
    queryKey: ["app-handoff"],
    queryFn: ({ signal }) => apiFetch(endpoints.handoffDescribe, { body: { request: link.request }, signal }),
    retry: false,
    staleTime: Infinity,
    gcTime: 0,
  });
  const leave = (result: HandoffResult) => navigation.leave(callbackUrl(link.state, result));

  async function confirm() {
    setBusy(true);
    setError(null);
    try {
      const { options } = await apiFetch(endpoints.handoffOptions, { body: { request: link.request } });
      const passkey = await getPasskey(options);
      if (passkey.status === "cancelled") return;
      const { code } = await apiFetch(endpoints.handoffApprove, { body: { request: link.request, response: { ...passkey.response, type: "public-key" } } });
      setApproved(code);
      leave({ code });
    } catch (caught) {
      if (isApiError(caught, "not_found")) setEnded(true);
      else setError(errorMessage(caught));
    } finally {
      setBusy(false);
    }
  }

  // The app closes this page on its own. The button is for a browser that did not follow.
  if (approved !== null) return <Gone title="Confirmed" text="Go back to the app to finish. This works for one minute." onLeave={() => leave({ code: approved })} />;
  if (ended || isApiError(request.error, "not_found")) {
    return <Gone title="This request has ended" text="It expired or was already used. Start again in the app." onLeave={() => leave({ error: "cancelled" })} />;
  }
  if (request.error) {
    return (
      <AuthLayout>
        <PageHeader size="display" title="Could not load the request" />
        <Notice variant="error">{errorMessage(request.error)}</Notice>
        <Button type="button" size="lg" className="w-full" onClick={() => void request.refetch()}>
          Try again
        </Button>
      </AuthLayout>
    );
  }
  if (!request.data) {
    return (
      <AuthLayout>
        <PageHeader size="display" title="Checking the request" />
        <DelayedSpinner label="Loading" />
      </AuthLayout>
    );
  }

  const supported = passkeysSupported();
  return (
    <AuthLayout>
      <Details data={request.data} name={link.name} />
      <Notice title="Only if you just asked for this in the app">If someone sent you this link, or you do not know why you see it, choose Cancel.</Notice>
      {!supported ? <Notice variant="error">{UNSUPPORTED_ERROR}</Notice> : null}
      {error ? <Notice variant="error">{error}</Notice> : null}
      <div className="flex flex-col gap-2">
        <Button type="button" size="lg" className="w-full" disabled={busy || !supported} aria-busy={busy} onClick={() => void confirm()}>
          <Icon name="fingerprint" size={20} />
          Continue with passkey
          {busy ? <DelayedSpinner label="Waiting for your passkey" /> : null}
        </Button>
        <Button type="button" variant="outline" size="lg" className="w-full" disabled={busy} onClick={() => leave({ error: "cancelled" })}>
          Cancel
        </Button>
      </div>
    </AuthLayout>
  );
}

function Details({ data, name }: { data: AppHandoffDescription; name: string | null }) {
  if (data.action === "sign-in") {
    return (
      <>
        <PageHeader size="display" title="Sign in on this iPhone?" description={`An app on this phone that says it is zptah wants to sign in to your account on ${window.location.host}.`} />
        <SettingsCard title="What it can do then">
          <SettingsRow icon="info" title="Use your account" description="It sees your computers, devices, sessions and activity, and can make invites and sign out other devices." />
          <SettingsRow icon="shield" title="No chats yet" description="It reads nothing on a computer until you confirm this phone there." />
          <SettingsRow icon="key" title="Stay signed in" description="For up to 30 days. You can sign it out in Settings, Security." />
        </SettingsCard>
      </>
    );
  }
  const computer = safeLabel(data.desktopName ?? "");
  const mono = data.action === "mono-full-access";
  return (
    <>
      <PageHeader
        size="display"
        title={mono ? "Give a Mono full access?" : "Show a device more?"}
        description={
          mono
            ? `The zptah app asks to let a Mono run commands and change files on ${computer} without asking first. This also allows changes to the Mono's browser settings. ${computer} does not check the name again, so a changed copy of the app could use this for another Mono there.`
            : `The zptah app asks to see more of ${computer}. It adds what you picked in the app. This can be any project or Mono there, including ones made later.`
        }
      />
      <SettingsCard>
        {mono ? <SettingsRow icon="info" title={name ? safeLabel(name) : "Mono"} description={`Name given by the app. Its id is ${safeLabel(data.monoId ?? "", 256)}`} /> : null}
        <SettingsRow icon="computer" title={computer} description="Computer" />
        <SettingsRow icon="smartphone" title={safeLabel(data.deviceName ?? "")} description={`The device that gets this. Its key: ${fingerprintLines(data.deviceFingerprint ?? "").join(" ")}`} />
      </SettingsCard>
    </>
  );
}

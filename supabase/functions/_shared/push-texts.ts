// Every notification text in one place, per language (Mehrsprachigkeit,
// 2026-11-10). pushNotificationToUsers() writes each person's notification in
// the language of their app (profiles.language); a new language is one more
// catalog below with the same keys -- TypeScript checks that none is missing.

import { en } from "./push-texts-en.ts";

export type Notice = { title: string; body: string };
type Who = string | null;

// "11. Jan. 2027" -- the same style as the app (2026-12-12).
function germanDate(iso: string): string {
  const d = new Date(iso);
  const months = ["Jan.", "Feb.", "März", "Apr.", "Mai", "Juni", "Juli", "Aug.", "Sept.", "Okt.", "Nov.", "Dez."];
  return `${d.getUTCDate()}. ${months[d.getUTCMonth()]} ${d.getUTCFullYear()}`;
}

const de = {
  someone: "Jemand",

  // --- photos and videos ---
  newPhotosTitleFallback: "Neues Foto",
  newPhotos: (p: { sender: Who; photos: number; videos: number; caption?: string | null }): string => {
    const sender = p.sender ?? de.someone;
    const total = p.photos + p.videos;
    // One photo with a title: the title is the message (2026-10-17).
    if (total <= 1 && p.caption) return `${sender}: ${p.caption}`;
    if (total <= 1) return `${sender} hat ${p.videos === 1 ? "ein Video" : "ein Foto"} geteilt.`;
    const kind = p.videos === 0 ? "Fotos" : p.photos === 0 ? "Videos" : "Fotos und Videos";
    return `${sender} hat ${total} neue ${kind} geteilt.`;
  },
  photosDeleted: (p: { actor: Who; count: number; album: string }): Notice => ({
    title: "Foto gelöscht",
    body: p.count === 1
      ? `${p.actor ?? de.someone} hat dein Foto aus ${p.album} gelöscht.`
      : `${p.actor ?? de.someone} hat ${p.count} deiner Fotos aus ${p.album} gelöscht.`,
  }),
  // "Foto melden" (2026-12-07): the Smile team removed a reported item.
  removedByTeam: (p: { video: boolean; album: string }): Notice => ({
    title: p.video ? "Video entfernt" : "Foto entfernt",
    body: `Das Smile-Team hat dein ${p.video ? "Video" : "Foto"} aus ${p.album} entfernt, weil es gemeldet wurde.`,
  }),
  mediaFailed: (p: { video: boolean; album: string }): Notice => ({
    title: "Hochladen fehlgeschlagen",
    body: `Dein ${p.video ? "Video" : "Foto"} in ${p.album} konnte nicht verarbeitet werden. Bitte versuche es noch einmal.`,
  }),
  frameFavorite: (p: { frame: string | null; video: boolean; album: string }): Notice => ({
    title: `${p.frame ?? "Ein Frame"} hat ${p.video ? "dein Video" : "dein Foto"} gemerkt ♥`,
    body: `Aus dem Album ${p.album} – jetzt ein Lieblingsbild am Frame.`,
  }),

  // --- Frames ---
  frameShowsNewAlbum: (p: { actor: Who; frame: string; album: string }): Notice => ({
    title: "Frame zeigt neues Album",
    body: `${p.actor ?? de.someone}: Der Frame ${p.frame} zeigt jetzt auch ${p.album}.`,
  }),
  frameAlbumRemoved: (p: { actor: Who; frame: string; album: string }): Notice => ({
    title: "Frame zeigt Album nicht mehr",
    body: `${p.actor ?? de.someone}: Der Frame ${p.frame} zeigt ${p.album} nicht mehr.`,
  }),
  frameCreated: (p: { actor: Who; frame: string; space: string }): Notice => ({
    title: "Neuer Frame",
    body: `${p.actor ?? de.someone} hat den Frame ${p.frame} in ${p.space} angelegt.`,
  }),
  frameDeleted: (p: { actor: Who; frame: string; space: string }): Notice => ({
    title: "Frame gelöscht",
    body: `${p.actor ?? de.someone} hat den Frame ${p.frame} in ${p.space} gelöscht.`,
  }),
  frameRunsAgain: (p: { frame: string }): Notice => ({
    title: `${p.frame} läuft wieder`,
    body: "Das Tablet wurde neu gestartet, z. B. nach einem Stromausfall. War der Frame angeheftet, bitte neu anheften.",
  }),
  framePaired: (p: { frame: string; space: string }): Notice => ({
    title: "Frame verbunden",
    body: `Der Frame ${p.frame} in ${p.space} ist jetzt verbunden und zeigt Fotos.`,
  }),
  frameRevoked: (p: { actor: Who; frame: string; space: string }): Notice => ({
    title: "Frame abgeschaltet",
    body: `${p.actor ?? de.someone} hat den Frame ${p.frame} in ${p.space} abgeschaltet.`,
  }),
  frameReactivated: (p: { actor: Who; frame: string; space: string }): Notice => ({
    title: "Frame wieder aktiv",
    body: `${p.actor ?? de.someone} hat den Frame ${p.frame} in ${p.space} wieder aktiviert.`,
  }),
  frameRenamed: (p: { actor: Who; oldName: string; newName: string }): Notice => ({
    title: "Frame umbenannt",
    body: `${p.actor ?? de.someone} hat den Frame ${p.oldName} in ${p.newName} umbenannt.`,
  }),
  frameVideoSound: (p: { actor: Who; frame: string; on: boolean }): Notice => ({
    title: "Frame-Einstellung geändert",
    body: `${p.actor ?? de.someone}: Am Frame ${p.frame} laufen Videos jetzt ${p.on ? "mit" : "ohne"} Ton.`,
  }),
  frameAlbumSwitch: (p: { actor: Who; frame: string; on: boolean }): Notice => ({
    title: "Frame-Einstellung geändert",
    body: `${p.actor ?? de.someone}: Am Frame ${p.frame} ist der Album-Wechsel jetzt ${p.on ? "erlaubt" : "aus"}.`,
  }),
  frameShowsNow: (p: { actor: Who; frame: string; album: string }): Notice => ({
    title: p.frame,
    body: `${p.actor ?? de.someone} hat ${p.frame} auf das Album ${p.album} gestellt.`,
  }),
  framePicture: (p: { actor: Who; frame: string; removed: boolean }): Notice => ({
    title: "Bild geändert",
    body: `${p.actor ?? de.someone} hat das Bild des Frames ${p.frame} ${p.removed ? "entfernt" : "geändert"}.`,
  }),
  frameAdminInvite: (p: { inviter: Who; frame: string }): Notice => ({
    title: "Einladung als Frame-Admin",
    body: `${p.inviter ?? de.someone} möchte dich zum Frame-Admin von ${p.frame} machen. Annehmen unter Neuigkeiten.`,
  }),

  // --- albums ---
  albumCreated: (p: { actor: Who; album: string; space: string }): Notice => ({
    title: "Neues Album",
    body: `${p.actor ?? de.someone} hat das Album ${p.album} in ${p.space} angelegt.`,
  }),
  // Made by someone with the right to create albums (migrations/0109): the
  // managers decide whether it goes onto a Frame.
  albumCreatedAsk: (p: { actor: Who; album: string; frame: string | null }): Notice => ({
    title: "Neues Album",
    body: `${p.actor ?? de.someone} hat das Album ${p.album} angelegt. Soll es ${p.frame ? `auf ${p.frame}` : "auf einem Frame"} laufen?`,
  }),
  albumRight: (p: { actor: Who; space: string; granted: boolean }): Notice => ({
    title: p.granted ? "Alben anlegen" : "Keine neuen Alben mehr",
    body: p.granted
      ? `${p.actor ?? de.someone} hat dir erlaubt, in ${p.space} Alben anzulegen.`
      : `Du kannst in ${p.space} keine neuen Alben mehr anlegen. Deine Alben bleiben.`,
  }),
  // An album creator suggests someone new (migrations/0111): the managers decide.
  inviteProposal: (p: { actor: Who; person: Who; album: string }): Notice => ({
    title: "Vorschlag",
    body: `${p.actor ?? de.someone} möchte ${p.person ?? de.someone} in ${p.album} einladen.`,
  }),
  proposalDecided: (p: { person: Who; album: string; approved: boolean }): Notice => ({
    title: p.approved ? "Vorschlag angenommen" : "Vorschlag abgelehnt",
    body: p.approved
      ? `${p.person ?? de.someone} wurde in ${p.album} eingeladen.`
      : `${p.person ?? de.someone} wird nicht in ${p.album} eingeladen.`,
  }),
  // "Darf Alben anlegen" by invitation (migrations/0110).
  albumCreatorInvite: (p: { actor: Who; space: string }): Notice => ({
    title: "Einladung",
    body: `${p.actor ?? de.someone} lädt dich ein, in ${p.space} Alben anzulegen.`,
  }),
  albumCreatorDecided: (p: { person: Who; space: string; accepted: boolean }): Notice => ({
    title: p.accepted ? "Einladung angenommen" : "Einladung abgelehnt",
    body: p.accepted
      ? `${p.person ?? de.someone} kann jetzt in ${p.space} Alben anlegen.`
      : `${p.person ?? de.someone} möchte in ${p.space} keine Alben anlegen.`,
  }),
  albumRenamed: (p: { actor: Who; oldName: string; newName: string }): Notice => ({
    title: "Album umbenannt",
    body: `${p.actor ?? de.someone} hat das Album ${p.oldName} in ${p.newName} umbenannt.`,
  }),
  albumCoverAutomatic: (p: { actor: Who; album: string }): Notice => ({
    title: "Titelbild automatisch",
    body: `${p.actor ?? de.someone}: ${p.album} zeigt wieder automatisch das neueste Foto.`,
  }),
  albumCoverNew: (p: { actor: Who; album: string }): Notice => ({
    title: "Neues Titelbild",
    body: `${p.actor ?? de.someone} hat ein neues Titelbild für ${p.album} festgelegt.`,
  }),
  memberInvite: (p: { album: string }): Notice => ({
    title: "Einladung ins Album",
    body: `Du wurdest ins Album ${p.album} eingeladen. Annehmen unter Neuigkeiten.`,
  }),
  shareInvite: (p: { album: string }): Notice => ({
    title: "Album mit dir geteilt",
    body: `Das Album ${p.album} kann jetzt auch dein Space sehen. Annehmen unter Neuigkeiten.`,
  }),
  memberLeft: (p: { name: Who; album: string }): Notice => ({
    title: "Album verlassen",
    body: `${p.name ?? de.someone} hat das Album ${p.album} verlassen.`,
  }),
  memberRemoved: (p: { actor: Who; album: string }): Notice => ({
    title: "Nicht mehr im Album",
    body: `${p.actor ?? de.someone} hat dich aus dem Album ${p.album} entfernt.`,
  }),
  shareAudienceChanged: (p: { name: Who; space: string; album: string }): Notice => ({
    title: `Neue Person sieht ${p.album}`,
    body: `${p.name ?? de.someone} ist jetzt Co-Admin von ${p.space} und sieht damit auch das Album ${p.album}.`,
  }),
  shareEnded: (p: { actor: Who; album: string; space: string }): Notice => ({
    title: "Nicht mehr geteilt",
    body: `${p.actor ?? de.someone} teilt das Album ${p.album} nicht mehr mit ${p.space}.`,
  }),

  // --- invitations and requests ---
  requestCreated: (p: { name: Who; album: string; share: boolean }): Notice => ({
    title: "Neue Anfrage",
    body: p.share
      ? `${p.name ?? de.someone} möchte das Album ${p.album} mit dem eigenen Space sehen. Antworten unter Neuigkeiten.`
      : `${p.name ?? de.someone} möchte im Album ${p.album} mitmachen. Antworten unter Neuigkeiten.`,
  }),
  inviteDecided: (p: { name: Who; album: string; share: boolean; accepted: boolean }): Notice => {
    const verb = p.accepted ? "angenommen" : "abgelehnt";
    return {
      title: "Einladung beantwortet",
      body: p.share
        ? `${p.name ?? de.someone} hat das Album ${p.album} für den eigenen Space ${verb}.`
        : `${p.name ?? de.someone} hat die Einladung ins Album ${p.album} ${verb}.`,
    };
  },
  requestDecided: (p: { album: string; share: boolean; accepted: boolean }): Notice => {
    const verb = p.accepted ? "angenommen" : "abgelehnt";
    return {
      title: "Anfrage beantwortet",
      body: p.share
        ? `Deine Anfrage, das Album ${p.album} mit deinem Space zu sehen, wurde ${verb}.`
        : `Deine Anfrage, im Album ${p.album} mitzumachen, wurde ${verb}.`,
    };
  },
  inviteExpired: (p: { name: Who; album: string }): Notice => ({
    title: "Einladung abgelaufen",
    body: `${p.name ?? de.someone} hat die Einladung ins Album ${p.album} nicht beantwortet.`,
  }),
  shareInviteExpired: (p: { name: Who; album: string }): Notice => ({
    title: "Einladung abgelaufen",
    body: `${p.name ?? de.someone} hat das Teilen von ${p.album} nicht beantwortet.`,
  }),
  ownRequestExpired: (p: { album: string; share: boolean }): Notice => ({
    title: "Anfrage abgelaufen",
    body: p.share
      ? `Deine Anfrage, das Album ${p.album} mit deinem Space zu sehen, wurde nicht beantwortet.`
      : `Deine Anfrage, im Album ${p.album} mitzumachen, wurde nicht beantwortet.`,
  }),

  // --- Spaces and Co-Admins ---
  coAdminInvite: (p: { space: string }): Notice => ({
    title: "Einladung als Co-Admin",
    body: `Du wurdest eingeladen, den Space ${p.space} als Co-Admin mitzuverwalten. Annehmen unter Neuigkeiten.`,
  }),
  coAdminInviteDecided: (p: { name: Who; space: string; accepted: boolean }): Notice => ({
    title: "Einladung beantwortet",
    body: `${p.name ?? de.someone} hat deine Einladung als Co-Admin von ${p.space} ${p.accepted ? "angenommen" : "abgelehnt"}.`,
  }),
  coAdminInviteExpired: (p: { name: Who; space: string }): Notice => ({
    title: "Einladung abgelaufen",
    body: `${p.name ?? de.someone} hat die Einladung als Co-Admin von ${p.space} nicht beantwortet.`,
  }),
  coAdminSteppedDown: (p: { name: Who; space: string }): Notice => ({
    title: "Co-Admin-Rolle abgegeben",
    body: `${p.name ?? de.someone} verwaltet den Space ${p.space} nicht mehr mit.`,
  }),
  coAdminRemoved: (p: { actor: Who; space: string }): Notice => ({
    title: "Nicht mehr Co-Admin",
    body: `${p.actor ?? de.someone} hat dich als Co-Admin von ${p.space} entfernt.`,
  }),
  nowAdmin: (p: { space: string }): Notice => ({
    title: "Du bist jetzt Admin",
    body: `Du bist jetzt Admin des Space ${p.space}.`,
  }),
  nowAdminAfterAccountDeleted: (p: { name: Who; space: string }): Notice => ({
    title: "Du bist jetzt Admin",
    body: `${p.name ?? de.someone} hat das Smile-Konto gelöscht. Du bist jetzt Admin des Space ${p.space}.`,
  }),
  spaceGoneWithAccount: (p: { name: Who; space: string }): Notice => ({
    title: "Space gelöscht",
    body: `${p.name ?? de.someone} hat das Smile-Konto gelöscht. Den Space ${p.space} mit allen Alben gibt es nicht mehr.`,
  }),
  spaceRenamed: (p: { actor: Who; oldName: string; newName: string }): Notice => ({
    title: "Space umbenannt",
    body: `${p.actor ?? de.someone} hat den Space ${p.oldName} in ${p.newName} umbenannt.`,
  }),
  spacePicture: (p: { actor: Who; space: string; removed: boolean }): Notice => ({
    title: "Bild geändert",
    body: `${p.actor ?? de.someone} hat das Bild von ${p.space} ${p.removed ? "entfernt" : "geändert"}.`,
  }),

  // --- the hourly health check (to a Space's managers) ---
  frameOffline: (p: { frame: string; space: string; hours: number }): Notice => ({
    title: "Frame offline",
    body: `Der Frame ${p.frame} in ${p.space} meldet sich seit ${p.hours} Stunden nicht (WLAN, Strom oder Tablet aus?).`,
  }),
  frameOnlineAgain: (p: { frame: string; space: string }): Notice => ({
    title: "Frame wieder online",
    body: `Der Frame ${p.frame} in ${p.space} ist wieder online.`,
  }),
  // The Frame runs a Smile older than app_config.min_app_version (0119).
  frameNeedsUpdate: (p: { frame: string; space: string }): Notice => ({
    title: `Frame ${p.frame} braucht ein Update`,
    body: `Bitte auf dem Tablet von ${p.space} Smile im Play Store aktualisieren. Bis dahin zeigt er nur die Fotos, die er schon hat.`,
  }),
  frameUpdated: (p: { frame: string; space: string }): Notice => ({
    title: "Frame aktualisiert",
    body: `Der Frame ${p.frame} in ${p.space} läuft wieder mit einem aktuellen Smile.`,
  }),
  // A Space admin who hasn't opened Smile for a long time (0122, 2026-12-11).
  adminAway: (p: { name: string; space: string; days: number; coAdmin: boolean }): Notice => ({
    title: `${p.name} ist nicht mehr erreichbar`,
    body: p.coAdmin
      ? `${p.name}, Admin von ${p.space}, war seit ${p.days} Tagen nicht mehr in Smile. Du verwaltest den Space weiter – frag am besten nach, ob alles in Ordnung ist.`
      : `${p.name}, Admin von ${p.space}, war seit ${p.days} Tagen nicht mehr in Smile. Fotos und Frames laufen weiter, aber niemand kann einladen oder Anfragen bestätigen. Bitte ${p.name}, Smile wieder zu öffnen.`,
  }),
  adminBack: (p: { name: string; space: string }): Notice => ({
    title: `${p.name} ist wieder da`,
    body: `${p.name} verwaltet ${p.space} wieder.`,
  }),
  spaceStorageHigh: (p: { space: string; percent: number; limitGb: number }): Notice => ({
    title: `${p.space}: ${p.percent} % belegt`,
    body: p.percent >= 100
      ? `Der Speicher (${p.limitGb} GB) ist voll. Neue Fotos und Videos kommen erst wieder an, wenn Platz frei wird oder mit einem größeren Frame-Abo.`
      : `Der Speicher (${p.limitGb} GB) wird knapp. Ist er voll, nimmt der Space keine neuen Fotos mehr an.`,
  }),
  spaceStorageOk: (p: { space: string }): Notice => ({
    title: `${p.space}: wieder genug Platz`,
    body: "Der Speicher eures Spaces hat wieder genug Platz.",
  }),
  // Frame subscription (2026-11-11, migrations/0102)
  planEndsSoon: (p: { space: string; trial: boolean; endsAt: string }): Notice => ({
    title: p.trial ? `${p.space}: Probezeit endet bald` : `${p.space}: Frame-Abo endet bald`,
    body: `Am ${germanDate(p.endsAt)} ist es so weit. Danach zeigen die Frames weiter alles, bekommen aber keine neuen Fotos. Abo wählen oder Gutschein einlösen geht auf der Space-Seite.`,
  }),
  planEnded: (p: { space: string; trial: boolean }): Notice => ({
    title: p.trial ? `${p.space}: Probezeit ist vorbei` : `${p.space}: Frame-Abo ist abgelaufen`,
    body: "Die Frames zeigen weiter alles, was sie haben, bekommen aber keine neuen Fotos. Abo wählen oder Gutschein einlösen geht auf der Space-Seite.",
  }),
  stillOngoing: (title: string): string => `${title} (weiterhin)`,

  // --- trash ---
  // canRestore (2026-12-12): only Admins/Co-Admins can undo it -- only
  // they read the deadline, with where; the others just what happened.
  trashed: (p: { actor: Who; kind: "channel" | "space"; name: string; purgeAt: string | null; canRestore?: boolean }): Notice => ({
    title: p.kind === "channel" ? "Album gelöscht" : "Space gelöscht",
    body: p.canRestore === false
      ? (p.kind === "channel"
        ? `${p.actor ?? de.someone} hat das Album ${p.name} gelöscht.`
        : `${p.actor ?? de.someone} hat den Space ${p.name} gelöscht. Die Alben darin siehst du nicht mehr.`)
      : `${p.actor ?? de.someone} hat ${p.kind === "channel" ? `das Album ${p.name}` : `den Space ${p.name} mit allen Alben und Frames`} gelöscht. Bis ${
        p.purgeAt ? germanDate(p.purgeAt) : "in 30 Tagen"
      } kannst du das im Papierkorb unter Neuigkeiten rückgängig machen.`,
  }),
  restored: (p: { actor: Who; kind: "channel" | "space"; name: string }): Notice => ({
    title: p.kind === "channel" ? "Album wiederhergestellt" : "Space wiederhergestellt",
    body: `${p.actor ?? de.someone} hat ${p.kind === "channel" ? `das Album ${p.name}` : `den Space ${p.name} mit allen Alben und Frames`} wiederhergestellt.`,
  }),
};

export type PushTexts = typeof de;

/** A notification written in the recipient's language. */
export type Localized = (t: PushTexts) => Notice;

const catalogs: Record<string, PushTexts> = { de, en };

/** The catalog for a language; German for an unknown or missing one. */
export function pushTexts(language?: string | null): PushTexts {
  return catalogs[language ?? "de"] ?? de;
}

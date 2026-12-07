-- "Foto melden" (2026-12-07, Google Play: users must be able to report
-- content). A report about a photo or video from someone else goes the same
-- way as Hilfe & Feedback (0113/0114): kind 'content', the item it is about,
-- the reason, and a snapshot of where it was (album, Space, sender) in case
-- the item is deleted later. The Verwaltung can delete the item from there.
alter table feedback_reports drop constraint feedback_reports_kind_check;
alter table feedback_reports add constraint feedback_reports_kind_check
  check (kind in ('problem', 'idea', 'question', 'content'));

alter table feedback_reports
  add column media_id uuid references media_items(id) on delete set null,
  add column media_info jsonb,
  add column report_reason text check (report_reason in ('offensive', 'privacy', 'spam', 'other'));

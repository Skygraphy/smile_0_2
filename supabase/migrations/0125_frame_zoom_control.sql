-- Frame controls (Ernst 2026-12-28): "back" joins level 2 (Blättern), and
-- zooming with two fingers gets its own switch "zoom": off on levels 1-2,
-- on from level 3. Additive only: older apps ignore the new key.

-- New Frames start on level 3: their switches include zoom.
alter table public.frames
  alter column controls set default
    '{"back": true, "next": true, "zoom": true, "album": false, "pause": true, "newest": true, "captions": false, "duration": false, "favorite": true, "overview": false, "playback": false, "easy_stop": true, "favorites": true, "sound_all": true}'::jsonb;

-- Existing Frames: zoom as their level says; "Eigene Auswahl" (null) keeps
-- zooming as before.
update public.frames
   set controls = coalesce(controls, '{}'::jsonb) || jsonb_build_object('zoom', coalesce(control_level, 3) >= 3)
 where not (coalesce(controls, '{}'::jsonb) ? 'zoom');

-- Level 2 now includes back.
update public.frames
   set controls = coalesce(controls, '{}'::jsonb) || '{"back": true}'::jsonb
 where control_level = 2;

# WhatStickers Feature Roadmap

This roadmap covers the WhatStickers native macOS app on the `native` branch.

## Now: Make editing easier

Implemented in the native macOS editor.

1. **Thumbnail timeline and more precise trimming**
   - Show video frames along the trim control and let people drag both ends of a clip.
   - Keep start and length fields for precise adjustments.
   - Acceptance: the selected range is clear before conversion, including for clips longer than 10 seconds.

2. **Crop and fit controls**
   - Offer a few simple ways to fit a wide or tall video into the square sticker canvas, with a clear preview of the result.
   - Preserve transparency where the source and format allow it; explain when the export uses a solid background.
   - Acceptance: the preview and exported animation use the same framing.

3. **Clearer conversion feedback**
   - Show the current encoding step and progress where available, and make cancel and error states easy to understand.
   - Explain common issues such as missing audio, unsupported video, or a result that cannot fit under WhatsApp's sticker size limit.
   - Acceptance: a failed conversion points to a useful next step without losing the selected clip range.

## Next: Make finished stickers easier to use

Implemented in the native macOS editor.

4. **Sticker library**
   - Save recent sticker projects locally with a small preview, source name, and date. Let people reopen, export, or remove an item.
   - Keep the library on the device and make its storage location and delete action clear.
   - Acceptance: removing a library item also removes its generated media, without touching the original video.

5. **Batch creation**
   - Queue several videos and export each result into its own clearly named folder.
   - Show per-item progress and allow an item to be skipped or retried.
   - Acceptance: one problem file does not stop the rest of the queue.

6. **Export choices**
   - Let people choose an output folder and filename, and optionally create a shareable package containing both the animated WebP and Ogg audio.
   - Keep the existing two-file export as the default.
   - Acceptance: exported files remain clearly paired and the app never overwrites an existing export without asking.

## Later: Add creative options

Implemented in the native macOS editor. Sources without audio export as standard WebP files locally. The linked device workflow sends sound stickers to Message yourself.

7. **Simple captions and visual adjustments**
   - Add optional text, placement, and a small set of contrast or color adjustments before export.
   - Keep controls lightweight and make the preview match the final sticker.
   - Acceptance: edited exports stay within the current size limit or explain how to reduce size.

8. **More input formats**
   - Consider GIF and additional common video formats after checking that audio handling and conversion quality remain predictable.
   - Explain when a source has no audio and offer a silent animated sticker only if WhatsApp compatibility is confirmed.
   - Acceptance: unsupported files are rejected with a clear message and do not crash the app.

9. **WhatsApp connection improvements**
   - Add a connection check and clearer steps for expired links, failed sends, and confirming receipt.
   - Keep pairing and account actions explicit, and continue sending only to the user's own chat unless a carefully scoped recipient feature is designed later.
   - Acceptance: the app distinguishes a missing link from an expired link, and a failed send can be retried without recreating the sticker.

## Delivery notes

- Start with the thumbnail timeline, crop controls, and conversion feedback; they improve the main workflow without needing an account or a service.
- Keep offline editing and export available even when WhatsApp is not linked.
- Check platform behavior and current WhatsApp sticker requirements before committing to format-specific promises.

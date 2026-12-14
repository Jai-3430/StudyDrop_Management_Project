# StudyDrop AI Summarizer

## What it does

The AI Summary action appears on each active document card. It can summarize:
- PDF files with selectable text
- DOCX files
- PPTX files
- TXT, Markdown, CSV, JSON and LOG files

Legacy .doc and .ppt files are not supported. Scanned/image-only PDFs are not supported because OCR is not included in this milestone.

Users can choose Short, Medium or Detailed summaries, then copy the result or download it as a .txt file. Summaries are not automatically stored in Supabase.

## Privacy and security

- The browser downloads the document from the user's private Supabase Storage using a short-lived signed URL.
- Text extraction happens in the browser. Only extracted text and the filename are sent to the StudyDrop /api/summarize endpoint.
- The endpoint requires a valid signed-in Supabase user session.
- The Gemini API key is read only from the Vercel server environment variable GEMINI_API_KEY; it is never placed in frontend code.
- The SQL migration adds a server-checked limit of 10 summary requests per user per hour.
- The UI tells users that extracted document text is sent to Google Gemini before they start.
- The summarizer does not save extracted text or summaries to the database.

Do not summarize confidential documents unless the document owner is comfortable sending extracted text to Google Gemini for processing.

## Supabase setup

1. Open the existing Supabase project.
2. Go to SQL Editor and create a new query.
3. Run the complete supabase-phase7-ai-summarizer.sql file once.
4. The migration creates a private usage counter and a restricted RPC. It does not change documents, user profiles, Storage files, or existing RLS policies.

## Vercel setup

In Vercel, open the StudyDrop project:
1. Go to Settings -> Environment Variables.
2. Add GEMINI_API_KEY with the Gemini API key value.
3. Select Preview and Production environments (or the environments you intend to use).
4. Optionally add GEMINI_MODEL with a supported Gemini model name. The default is gemini-3.1-flash-lite.
5. Save the variables and redeploy the relevant deployment so the function receives them.

Never paste the Gemini key into script.js, ai-summarizer.js, HTML, GitHub, or this chat.

## Limits

- Maximum extracted text: 180,000 characters per document.
- Maximum AI summaries: 10 per authenticated user per hour.
- Large documents are summarized in sections and then combined.
- Google Gemini usage may be subject to the limits and pricing of the API key's Google AI project.
- Vercel Functions must be enabled for the /api/summarize endpoint to run.

## Deployment and testing

1. Deploy the feature branch to a Vercel Preview first.
2. Add GEMINI_API_KEY to the Preview environment and run the SQL migration in Supabase.
3. Sign in with a normal StudyDrop user.
4. Test one small PDF, one DOCX and one PPTX.
5. Test with another user account and confirm each user can summarize only files they can already read.
6. Check that the API key is not present in browser source, network response bodies, or GitHub files.
7. After successful preview testing, promote the reviewed change to the configured Vercel production branch.

Do not test by changing or deleting production documents. The feature reads existing files and does not update them.

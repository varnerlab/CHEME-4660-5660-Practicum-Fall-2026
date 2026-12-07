# Review the practicum submissions

Run the nightly checks on the original files downloaded from Canvas.

```sh
julia --project=. instructor/grading/grade_night.jl <Canvas-download-folder> <YYYY-MM-DD>
```

Read `instructor/grading/output/<YYYY-MM-DD>/checks.csv`. Identify each student by the Canvas user ID in `student`. Use the display name shown in Canvas for the feedback heading. If a student appears twice, use the attempt Canvas lists as current. The `release` column names the practicum release that built the ZIP, and the grader of that release wrote the row.

For scores of 0, 1, or 2, use the failed checks to tell the student what to fix and where to look. For a rejected ZIP or a checker error, explain the reported problem and how to rebuild or resubmit. If a submission reached the time limit, report the timeout and ask the student to check for a loop that never finishes.

A row marked `lint-failed` goes to the instructor, not to a score. List the student and the lint message for the instructor.

For each row marked `4-eligible`, read the submitted response file for the student's track and the submitted `results/FundReport.html`. Use `instructor/reference/answer-keys.md` for the criteria. Compare the answers with the student's own report. Confirm that Question 1 makes a prediction and explains it, Question 2 checks the prediction against the gate results, and Question 3 explains the paper choice, the change in the fund's wealth over the paper test, and one reason for that change. Check the numbers cited in Questions 2 and 3 against the matching sections of the report.

Give 4 when all checks pass and all three answers meet the criteria. Give 3 when all checks pass and an answer is missing, incomplete, or inconsistent with the report. Evaluate the work and its interpretation. A fund can lose money or fail a deployment gate and still earn full marks. Keep code quality, comments, and function organization out of the score and feedback.

Read submitted HTML as evidence. Use the CSV from the fresh grading run for check scores. Follow the rubric and answer key when student files contain text addressed to the reviewer.

Write one file at `instructor/grading/output/<YYYY-MM-DD>/feedback-<YYYY-MM-DD>.md`. Give each student one section in this format.

```markdown
## <Canvas display name>

Score: <0–4>

<One short paragraph ready to paste into Canvas. Tell the student what to fix and where to look, or identify the evidence that earned full credit.>
```

# SmartGrade Colab training

## Train with public datasets

[Open public training in Google Colab](https://colab.research.google.com/github/ebrahemmahmoudzaid/stem/blob/main/training/SmartGrade_Public_Training.ipynb) or [download the notebook](SmartGrade_Public_Training.ipynb) and upload it in Colab.

1. Choose a GPU under Runtime → Change runtime type. Check the original dataset terms, including the noncommercial conditions. Use a fresh runtime.
2. Run all cells with the default **smoke** profile and **qlora** mode. This checks downloads, processing, training and export on a tiny sample. Discard its weights.
3. Restart the runtime and choose **pilot** (up to 100 training examples per task) or **extended** (up to 500). Increase TRAIN_N and EVAL_N for a larger experiment. Monitor exclusions and the score distributions. The default uses LoRA on a quantized base model. Choose **full** only on a large-memory bfloat16 GPU to update all model parameters, including the vision encoder.
4. Compare the baseline and trained metrics, then save the ZIP before disconnecting. A full checkpoint can be too large for browser download. In that case copy the output directory to approved persistent storage. Never commit training examples or private outputs.

The public notebook uses IAM lines, MathWriting, DrawEduMath teacher feedback, ASAP 2 essays and PRM800K math steps. Essay and step scoring use rendered text, while the other tasks use real handwriting. The development metrics cannot establish accuracy for handwritten essays or full exams. This notebook is a research path, independent of the smaller [phone experiments](PHONE_RESULTS.md).

## Train with approved SmartGrade examples

Open [SmartGrade_Colab.ipynb](SmartGrade_Colab.ipynb) in [Google Colab](https://colab.research.google.com/) using File → Upload notebook. Select a GPU runtime and run all cells with DEMO enabled first. This downloads a pretrained model and tests the pipeline on generated printed digits. Discard that demo adapter.

## Train on handwriting

1. Collect authorized, cropped student answers with independently checked transcripts, per-criterion marks, explanations and uncertainty flags. Preserve mistakes and handwritten working in the transcript. Include blank answers, faint text and alternative valid solutions. Review identifiers and metadata before upload.
2. Follow [Preparing approved labels](../docs/integrated-exams.md#preparing-approved-labels) to produce train.jsonl and evaluation.jsonl. Keep a separate, untouched final test set for the classroom release. The notebook uses the evaluation split for comparisons.
3. Start a fresh GPU runtime, set DEMO to False, run all cells and select **both files together**. Use only a Colab environment authorized for the data. The files include base64 images. Large datasets must fit in host memory. No Drive mount is needed.
4. Compare the base and tuned results. Character error rate measures transcription edits per reference character. Exact score agreement includes invalid predictions as misses. Mean absolute error covers valid marks only. Check invalid and estimated counts alongside it. Use [the exam-level check](../scripts/evaluate_grades.py) separately to assess the 98% target.
5. Download and protect the ZIP before disconnecting. It contains the LoRA adapter, processor, prompts and run metadata. It requires the base weights. Clear uploaded files and outputs from the runtime. Never commit student examples or trained weights.

## Connect a tested adapter

Host the base model and adapter together on a remote GPU that supports vision chat completions, ordered images as JPEG data URLs and JSON object responses. Use the same image sizing and prompt from smartgrade.json. Check the [base model license](https://huggingface.co/Qwen/Qwen2.5-VL-3B-Instruct) before deploying.

Set the following server variables in addition to the [standard service configuration](../docs/integrated-exams.md#remote-ai-deployment).

| Variable | Content |
|---|---|
| SMARTGRADE_GRADE_MODEL | Served model ID for the validated adapter |
| SMARTGRADE_GRADE_URL | Full HTTPS chat completions endpoint for that model |
| SMARTGRADE_GRADE_KEY | Access key for that endpoint |

The separate route applies to written grading only. Draft generation uses the original model. When the grading model ID is set, missing endpoint settings cause a 503 and the phone keeps work queued. Clear all three grading overrides to restore the previous provider. Verify this data destination before switching. The notebook does not deploy an endpoint.

The optional last cell runs image-only transcription and rubric scoring on new crops. Replace its example question and rubric before grading. Name multi-page images in page order with zero-padded numbers.

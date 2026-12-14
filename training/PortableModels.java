package com.smartgrade.pilot;

import java.io.DataInputStream;
import java.io.IOException;
import java.io.InputStream;
import java.util.regex.Matcher;
import java.util.regex.Pattern;

/** Experimental offline inference. Pass AssetManager.open(...) streams on Android.
 * Caller owns streams. No connection to production grading or automatic scores.
 */
public final class PortableModels {
    private PortableModels() {}

    public static final class Glyph {
        public static final String LABELS = "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabdefghnqrt";
        private final byte[] input = new byte[784*128], output = new byte[128*47];
        private final float[] hiddenBias = new float[128], outputBias = new float[47];
        private final float a, b;

        public Glyph(InputStream weights) throws IOException {
            DataInputStream in = new DataInputStream(weights);
            if (in.readInt()!=0x53474731) throw new IOException("Expected SGG1");
            a = in.readFloat()/255f;
            in.readFully(input);
            for (int i=0;i<128;i++) hiddenBias[i]=in.readFloat();
            b = in.readFloat();
            in.readFully(output);
            for (int i=0;i<47;i++) outputBias[i]=in.readFloat();
        }

        /** Upright 28x28 row-major grayscale, centered white ink on black. */
        public char predict(byte[] image) {
            if (image.length!=784) throw new IllegalArgumentException("Expected 784 pixels");
            int[] sums = new int[128];
            for (int i=0;i<784;i++) {
                int pixel = image[i]&255;
                if (pixel==0) continue;
                for (int j=0;j<128;j++) sums[j]+=pixel*input[i*128+j];
            }
            float[] logits = outputBias.clone();
            for (int j=0;j<128;j++) {
                float h = (sums[j]*a+hiddenBias[j])*b;
                if (h>0) for(int k=0;k<47;k++) logits[k]+=h*output[j*47+k];
            }
            int label=0;
            for (int i=1;i<47;i++) if (logits[i]>logits[label]) label=i;
            return LABELS.charAt(label);
        }
    }

    /** Only for the original ASAP item matching the loaded weight file. */
    public static final class Marks {
        private static final Pattern WORD = Pattern.compile("[a-z0-9]+");
        private final byte[] weights = new byte[4096];
        private final float scale, bias;
        private final int maximum;

        public Marks(InputStream weightsFile) throws IOException {
            DataInputStream in = new DataInputStream(weightsFile);
            if (in.readInt()!=0x53474d31) throw new IOException("Expected SGM1");
            maximum = in.readInt();
            bias = in.readFloat();
            scale = in.readFloat();
            in.readFully(weights);
        }

        public int predict(String transcript) {
            boolean[] active = new boolean[4096];
            Matcher words = WORD.matcher(transcript.toLowerCase(java.util.Locale.ROOT));
            String last = null;
            while (words.find()) {
                String w = words.group();
                active[w.hashCode()&4095] = true;
                if (last!=null) active[(last+" "+w).hashCode()&4095] = true;
                last=w;
            }
            int sum=0, count=0;
            for (int i=0;i<4096;i++) if (active[i]) {
                sum+=weights[i];
                count++;
            }
            double score=bias+scale*sum/Math.sqrt(Math.max(1,count));
            return (int)Math.round(Math.max(0, Math.min(maximum,score)));
        }
    }
}

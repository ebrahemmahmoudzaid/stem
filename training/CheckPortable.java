import com.smartgrade.pilot.PortableModels;
import java.io.*;
import java.util.*;

public class CheckPortable {
    public static void main(String[] args) throws Exception {
        DataInputStream input = new DataInputStream(new BufferedInputStream(System.in));
        File dir = new File(args[0]);
        PortableModels.Glyph glyph;
        try (FileInputStream f = new FileInputStream(new File(dir,"glyph.bin"))) {
            glyph = new PortableModels.Glyph(f);
        }
        byte[] image = new byte[784];
        int n = input.readInt(), correct = 0;
        long elapsed=0;
        for(int i=0;i<n;i++) {
            input.readFully(image);
            int label=input.readUnsignedByte();
            long start=System.nanoTime();
            char result=glyph.predict(image);
            elapsed+=System.nanoTime()-start;
            if (result==PortableModels.Glyph.LABELS.charAt(label)) correct++;
        }
        System.out.printf(Locale.ROOT,"glyph %d/%d %.2f us%n",correct,n,elapsed/1000.0/n);
        for (int k:new int[]{1,2,5,6,10}) {
            PortableModels.Marks model;
            try(FileInputStream f = new FileInputStream(new File(dir,"marks-"+k+".bin"))) {
                model = new PortableModels.Marks(f);
            }
            n=input.readInt();
            correct=0;
            elapsed=0;
            for(int i=0;i<n;i++) {
                byte[] text = new byte[input.readInt()];
                input.readFully(text);
                int target=input.readUnsignedByte();
                String answer = new String(text,"UTF-8");
                long start=System.nanoTime();
                int mark = model.predict(answer);
                elapsed+=System.nanoTime()-start;
                if(mark==target) correct++;
            }
            System.out.printf(Locale.ROOT,"marks-%d %d/%d %.2f us%n",k,correct,n,elapsed/1000.0/n);
        }
    }
}

package com.smartgrade.smartgrade.omr;

/** The sheet could not be located or processed (message is user-facing). */
public class OmrException extends Exception {
    public OmrException(String message) {
        super(message);
    }
}

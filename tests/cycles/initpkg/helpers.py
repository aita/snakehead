"""Imports the package game, still initialising; banner() reads game.VERSION when it runs."""
import game


def shout(s: str) -> str:
    return s.upper() + "!"


def banner() -> str:
    return "game " + game.VERSION

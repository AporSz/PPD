#!/usr/bin/env python3
import argparse
import random
from pathlib import Path


PROJECT_COUNT = 10
STUDENT_COUNT = 300
MIN_GRADES_PER_PROJECT = 250
MAX_GRADES_PER_PROJECT = 300
MIN_GRADE = 1
MAX_GRADE = 10
DISQUALIFICATION_PROBABILITY = 0.05


def main():
    parser = argparse.ArgumentParser(
        description="Generate the HW6 student grades input files."
    )
    parser.add_argument(
        "--seed",
        type=int,
        help="optional random seed for reproducible input files",
    )
    args = parser.parse_args()

    rng = random.Random(args.seed)
    output_dir = Path(__file__).resolve().parent / "files"
    output_dir.mkdir(parents=True, exist_ok=True)

    for project in range(1, PROJECT_COUNT + 1):
        grade_count = rng.randint(MIN_GRADES_PER_PROJECT, MAX_GRADES_PER_PROJECT)
        student_ids = rng.sample(range(1, STUDENT_COUNT + 1), grade_count)
        rng.shuffle(student_ids)

        output_file = output_dir / f"project{project}.txt"
        with output_file.open("w", encoding="ascii") as output:
            for student_id in student_ids:
                if rng.random() < DISQUALIFICATION_PROBABILITY:
                    grade = -1
                else:
                    grade = rng.randint(MIN_GRADE, MAX_GRADE)
                output.write(f"{student_id} {grade}\n")

        print(f"Generated {grade_count} grades in {output_file}")


if __name__ == "__main__":
    main()

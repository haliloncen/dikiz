module Main where

import qualified Data.Map as M

-- | Word count.
count :: [String] -> M.Map String Int
count = foldr (\w -> M.insertWith (+) w 1) M.empty

main :: IO ()
main = print (count ["a", "b", "a"])
